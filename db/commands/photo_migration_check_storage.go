package commands

import (
	"context"
	"crypto/rand"
	"encoding/xml"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/filesystem"
)

type photoOriginalProbe func(key string) photoCheckResult

func openPhotoOriginalProbe(ctx context.Context, dir string, s3 core.S3Config) (photoOriginalProbe, func()) {
	if s3.Enabled {
		return s3PhotoOriginalProbe(ctx, s3)
	}
	// PocketBase NewLocal would create the directory if it did not exist.
	root, err := os.OpenRoot(filepath.Join(dir, core.LocalStorageDirName))
	if err != nil {
		return unverifiedPhotoProbe("local storage directory is missing or inaccessible; verify the media mount")
	}
	return func(key string) photoCheckResult { return localPhotoOriginal(root, key) },
		func() { _ = root.Close() }
}

func unverifiedPhotoProbe(reason string) (photoOriginalProbe, func()) {
	return func(string) photoCheckResult { return photoCheckResult{photoUnsafe, reason} }, nil
}

func localPhotoOriginal(root *os.Root, key string) photoCheckResult {
	if strings.HasSuffix(key, ".attrs") {
		return photoCheckResult{photoUnsafe, "filename uses the reserved local metadata suffix"}
	}
	local, err := filepath.Localize(key)
	if err != nil {
		return photoCheckResult{photoUnsafe, "filename cannot be safely probed on this filesystem"}
	}
	// Refuse symlinks, including dangling ones, and non-directory parents.
	// Don't let a bad original or parent path masquerade as a missing file.
	parent := filepath.Dir(local)
	for _, dir := range []string{filepath.Dir(parent), parent} {
		info, err := root.Lstat(dir)
		if err != nil {
			return localPhotoLookupError(err)
		}
		if info.Mode()&os.ModeSymlink != 0 {
			return photoCheckResult{photoUnsafe, "legacy storage parent is a symbolic link; the check does not follow directory links or tell whether they are dangling. This does not prove a missing original or bad mount; a working directory link may still be usable during migration"}
		}
		if !info.IsDir() {
			return photoCheckResult{photoUnsafe, "legacy storage parent is not a regular directory"}
		}
	}
	info, err := root.Lstat(local)
	if err != nil {
		return localPhotoLookupError(err)
	}
	if !info.Mode().IsRegular() {
		return photoCheckResult{photoUnsafe, "local original is not a regular file"}
	}
	if info.Size() == 0 {
		return photoCheckResult{photoUnsafe, "local original is empty"}
	}
	file, err := root.Open(local)
	if err != nil {
		return photoCheckResult{photoUnsafe, "cannot open local original; check access and stop other writers"}
	}
	defer file.Close()
	opened, err := file.Stat()
	if err != nil || !os.SameFile(info, opened) || info.Size() != opened.Size() || !info.ModTime().Equal(opened.ModTime()) || !readOriginalByte(file) {
		return photoCheckResult{photoUnsafe, "cannot read local original or it changed during the check"}
	}
	return photoCheckResult{status: photoReadable}
}

func localPhotoLookupError(err error) photoCheckResult {
	if errors.Is(err, os.ErrNotExist) {
		return photoCheckResult{photoAbsent, "local original does not exist"}
	}
	return photoCheckResult{photoUnsafe, "cannot inspect local original; check storage access"}
}

func readOriginalByte(reader io.Reader) bool {
	var b [1]byte
	_, err := io.ReadFull(reader, b[:])
	return err == nil
}

func s3PhotoOriginalProbe(ctx context.Context, c core.S3Config) (photoOriginalProbe, func()) {
	endpoint := c.Endpoint
	if !strings.Contains(endpoint, "://") {
		endpoint = "https://" + endpoint
	}
	parsed, err := url.Parse(endpoint)
	if err != nil || (parsed.Scheme != "https" && parsed.Scheme != "http") || parsed.Hostname() == "" ||
		parsed.User != nil || strings.ContainsAny(endpoint, "?#") ||
		c.Bucket == "" || strings.ContainsAny(c.Bucket, `/\%@?#:`) ||
		c.Region == "" || c.AccessKey == "" || c.Secret == "" {
		return unverifiedPhotoProbe("persisted S3 settings are incomplete or unsupported; check the bucket and endpoint configuration")
	}
	fsys, err := filesystem.NewS3(c.Bucket, c.Region, c.Endpoint, c.AccessKey, c.Secret, c.ForcePathStyle)
	if err != nil {
		return unverifiedPhotoProbe("cannot initialize the persisted S3 storage configuration")
	}
	fsys.SetContext(ctx)
	// PocketBase's signer uses http.DefaultClient and its public filesystem
	// folds NoSuchBucket, NoSuchKey and any 404 into ErrNotFound. Intercept
	// the status and bounded XML before that happens, retaining the real
	// request signing and key/endpoint construction. Only this standalone
	// command (before app startup) may install this client.
	originalClient := http.DefaultClient
	http.DefaultClient = &http.Client{
		Timeout:   12 * time.Second,
		Transport: photoS3Transport{http.DefaultTransport},
	}
	return func(key string) photoCheckResult {
			// PocketBase parses the key as a URL. Do not query a different
			// key if a custom filename is interpreted as URL syntax.
			if strings.ContainsAny(key, "?#%") || path.Clean(key) != key {
				return photoCheckResult{photoUnsafe, "filename cannot be safely probed as an exact S3 key"}
			}
			reader, err := fsys.GetReader(key)
			if err != nil {
				var problem *photoS3Problem
				if errors.As(err, &problem) {
					return problem.photoCheckResult
				}
				return photoCheckResult{photoUnsafe, "S3 request failed; check connectivity and storage access"}
			}
			defer reader.Close()
			if !readOriginalByte(reader) {
				return photoCheckResult{photoUnsafe, "cannot read S3 original content"}
			}
			return photoCheckResult{status: photoReadable}
		},
		func() {
			_ = fsys.Close()
			http.DefaultClient = originalClient
		}
}

type photoS3Verification struct {
	attempted bool
	failure   string
}

// Run after the workers join, once for the first readable candidate in scan
// order. Do not rewrite the actual absent or unsafe findings.
func (v *photoS3Verification) verifyBatch(batch []photoCheckRef, probe photoOriginalProbe) (notice string) {
	for i := range batch {
		ref := &batch[i]
		if ref.result.status != photoReadable {
			continue
		}
		if !v.attempted {
			v.attempted = true
			v.failure = verifyS3PhotoPrefix(*ref, probe, ".wanderer-photo-check-"+rand.Text())
			notice = v.failure
		}
		if v.failure != "" {
			ref.result = photoCheckResult{photoUnsafe, "S3 original response was not verified"}
		}
	}
	return notice
}

func verifyS3PhotoPrefix(ref photoCheckRef, probe photoOriginalProbe, artificialName string) string {
	// A leading dot is outside PocketBase's upload filename format. Check
	// against the record's entire legacy list anyway (e.g. manually seeded
	// names). If a stored object collides, fail on its response; never retry.
	if slices.Contains(ref.legacyNames, artificialName) {
		return "the artificial test name collides with a database reference"
	}
	result := probe(path.Dir(ref.key) + "/" + artificialName)
	switch result.status {
	case photoAbsent: // For S3, only an explicit 404 NoSuchKey.
		return ""
	case photoReadable:
		return "an artificial missing key was readable (an unexpected object or a catch-all endpoint)"
	default:
		return "the artificial missing key could not be confirmed (" + result.reason + ")"
	}
}

// Structured and deliberately redacted. HTTP and XML error text can contain
// credentials, signed requests, URLs or user-controlled data.
type photoS3Problem struct{ photoCheckResult }

func (e *photoS3Problem) Error() string { return e.reason }

type photoS3Transport struct{ next http.RoundTripper }

func (t photoS3Transport) RoundTrip(req *http.Request) (*http.Response, error) {
	if req.Method != http.MethodGet || req.URL.User != nil || req.URL.RawQuery != "" || req.URL.ForceQuery {
		return nil, &photoS3Problem{photoCheckResult{photoUnsafe, "unexpected S3 request; only exact-key GETs are allowed"}}
	}
	resp, err := t.next.RoundTrip(req)
	if err != nil {
		return nil, &photoS3Problem{photoCheckResult{photoUnsafe, "S3 request failed; check connectivity and storage access"}}
	}
	if resp.StatusCode == http.StatusOK && resp.ContentLength > 0 && resp.Header.Get("ETag") != "" {
		return resp, nil
	}
	defer resp.Body.Close()
	return nil, &photoS3Problem{classifyPhotoS3Response(resp)}
}

func classifyPhotoS3Response(resp *http.Response) photoCheckResult {
	reason := "unexpected S3 original response; check the endpoint and storage configuration"
	switch {
	case resp.StatusCode == http.StatusOK && resp.ContentLength == 0:
		reason = "S3 original is empty"
	case resp.StatusCode == http.StatusUnauthorized || resp.StatusCode == http.StatusForbidden:
		reason = "S3 refused access; check bucket and object permissions"
	case resp.StatusCode >= 500:
		reason = "S3 service error; check storage availability"
	case resp.StatusCode == http.StatusNotFound:
		const limit = 8 << 10
		wire, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
		var fault struct {
			XMLName xml.Name `xml:"Error"`
			Code    string   `xml:"Code"`
		}
		reason = "ambiguous S3 404; cannot establish that the original is missing"
		if err == nil && len(wire) <= limit && xml.Unmarshal(wire, &fault) == nil {
			switch fault.Code {
			case "NoSuchKey":
				return photoCheckResult{photoAbsent, "S3 reported NoSuchKey"}
			case "NoSuchBucket":
				reason = "configured S3 bucket does not exist; verify the matching storage"
			}
		}
	}
	return photoCheckResult{photoUnsafe, reason}
}
