package commands

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"pocketbase/util"
	"strings"
	"sync"
	"unicode"
	"unicode/utf8"

	"github.com/pocketbase/pocketbase"
	pbcmd "github.com/pocketbase/pocketbase/cmd"
)

// PhotoMigrationCheckRequested validates the environment before either path can bootstrap.
func PhotoMigrationCheckRequested(lookup func(string) (string, bool)) (bool, error) {
	mode, _ := lookup("PHOTO_MIGRATION_MODE")
	if mode != "" && mode != "migrate" && mode != "check" {
		return false, errors.New("PHOTO_MIGRATION_MODE must be check or migrate (default when empty or unset)")
	}
	missing, _ := lookup(util.PhotoMigrationMissingEnv)
	if _, err := util.PhotoMigrationIgnoreMissing(missing); err != nil {
		return false, err
	}
	return mode == "check", nil
}

// RunPhotoMigrationCheck uses the PocketBase CLI definitions, but never executes
// a PocketBase command or bootstraps the app. The returned code is the OS exit.
func RunPhotoMigrationCheck(ctx context.Context, app *pocketbase.PocketBase, args []string, stdout, stderr io.Writer) int {
	dir, encryptionEnv, err := photoCheckFlags(app, args)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 2
	}
	out := bufio.NewWriter(stdout)
	exit, err := checkLegacyPhotos(ctx, dir, os.Getenv(encryptionEnv), out)
	if flushErr := flushPhotoCheck(out); flushErr != nil {
		err = flushErr
	}
	if err != nil {
		// The check returns only operator-facing messages, never raw driver,
		// HTTP, or settings errors.
		fmt.Fprintln(stderr, "Photo migration check incomplete:", err)
		return 2
	}
	return exit
}

func photoCheckFlags(app *pocketbase.PocketBase, args []string) (dir, encryptionEnv string, err error) {
	usage := errors.New("PHOTO_MIGRATION_MODE=check expects serve with valid PocketBase flags (including --dir and --encryptionEnv)")
	// New() has eagerly tried parsing the global flags without knowing the
	// serve flags. Restore their defaults and parse once with the full flag set.
	for _, name := range []string{"dir", "encryptionEnv", "dev", "queryTimeout"} {
		flag := app.RootCmd.PersistentFlags().Lookup(name)
		if err := flag.Value.Set(flag.DefValue); err != nil {
			return "", "", usage
		}
	}
	serve := pbcmd.NewServeCommand(app, false)
	app.RootCmd.AddCommand(serve)
	cmd, rest, err := app.RootCmd.Find(args)
	if err != nil || cmd != serve || serve.ParseFlags(rest) != nil || serve.Flags().NArg() != 0 {
		return "", "", usage
	}
	dir, _ = serve.Flags().GetString("dir")
	encryptionEnv, _ = serve.Flags().GetString("encryptionEnv")
	if strings.TrimSpace(dir) == "" || strings.HasPrefix(dir, "-") ||
		strings.HasPrefix(encryptionEnv, "-") || strings.ContainsAny(encryptionEnv, "= \t\r\n") {
		return "", "", usage
	}
	// PocketBase appends its SQLite options to a bare path. A literal "?"
	// or a leading "file:" would make normal startup open a different DB.
	if p := filepath.Join(dir, "data.db"); strings.ContainsRune(p, '?') || strings.HasPrefix(p, "file:") {
		return "", "", errors.New("the selected --dir must be a regular path, not SQLite URI syntax")
	}
	return dir, encryptionEnv, nil
}

type photoCheckStatus uint8

const (
	photoReadable photoCheckStatus = iota
	photoAbsent
	photoUnsafe
	photoSkipped
)

type photoCheckResult struct {
	status photoCheckStatus
	reason string
}

type photoCheckTotals [4]int

func (t photoCheckTotals) eligible() int {
	return t[photoReadable] + t[photoAbsent] + t[photoUnsafe]
}

func (t photoCheckTotals) summarize(out io.Writer) {
	fmt.Fprintf(out, "%d eligible; %d readable, %d absent, %d unsafe or unverified; %d skipped by legacy rules.\n",
		t.eligible(), t[photoReadable], t[photoAbsent], t[photoUnsafe], t[photoSkipped])
}

func (t photoCheckTotals) finish(out io.Writer) int {
	fmt.Fprint(out, "Total: ")
	t.summarize(out)
	if t[photoSkipped] > 0 {
		fmt.Fprintln(out, "Skipped references will not migrate when the legacy photo fields are removed. Their originals were not probed.")
	}
	switch {
	case t.eligible() == 0:
		fmt.Fprintln(out, "No eligible legacy originals to probe.")
	case t[photoReadable] == 0:
		fmt.Fprintln(out, "No eligible original was verified readable. Verify the matching storage; reported absence does not establish individual missing originals.")
		return 1
	case t[photoAbsent]+t[photoUnsafe] > 0:
		fmt.Fprintln(out, "Findings require attention: reconnect or restore matching media and resolve access or storage errors before upgrading.")
		return 1
	default:
		fmt.Fprintln(out, "Readable originals found for all eligible references. This does not verify the full data or test the upgrade.")
	}
	return 0
}

type photoCheckRef struct {
	record, key string
	legacyNames []string // complete name list for this record, even across batches
	order       int
	cover       bool
	needsProbe  bool
	result      photoCheckResult
}

func flushPhotoCheck(out *bufio.Writer) error {
	if out.Flush() != nil {
		return errors.New("could not write the diagnosis")
	}
	return nil
}

func checkLegacyPhotos(ctx context.Context, dir, encryptionKey string, out *bufio.Writer) (int, error) {
	fmt.Fprintln(out, "PHOTO_MIGRATION_MODE=check: read-only photo migration check. Admin-only: findings can contain private photo keys.")
	if err := flushPhotoCheck(out); err != nil {
		return 2, err
	}
	dbPath, err := filepath.Abs(filepath.Join(dir, "data.db"))
	if err != nil {
		return 2, errors.New("cannot resolve the selected data directory")
	}
	dbInfo, err := inspectPhotoCheckSnapshot(dbPath)
	if err != nil {
		return 2, err
	}
	db, err := openPhotoCheckDB(dbPath)
	if err != nil {
		return 2, errors.New("cannot open the PocketBase database read-only")
	}
	defer db.Close()
	collections, err := legacyPhotoCollections(ctx, db)
	if err != nil {
		return 2, err
	}
	storage, err := photoCheckSettings(ctx, db, encryptionKey)
	if err != nil {
		return 2, err
	}

	var probe photoOriginalProbe
	var closeProbe func()
	var s3Verification photoS3Verification
	defer func() {
		if closeProbe != nil {
			closeProbe()
		}
	}()
	var total photoCheckTotals
	for _, collection := range collections {
		fmt.Fprintf(out, "%s:\n", collection.name)
		if err := flushPhotoCheck(out); err != nil {
			return 2, err
		}
		var counts photoCheckTotals
		err = scanLegacyPhotos(ctx, db, collection, func(batch []photoCheckRef) error {
			if len(batch) == photoCheckBatchSize {
				seen := counts.eligible() + counts[photoSkipped]
				fmt.Fprintf(out, "  Checking legacy photo references %d-%d.\n", seen+1, seen+len(batch))
				if err := flushPhotoCheck(out); err != nil {
					return err
				}
			}
			for _, ref := range batch {
				if ref.needsProbe && probe == nil {
					probe, closeProbe = openPhotoOriginalProbe(ctx, filepath.Dir(dbPath), storage)
					break
				}
			}
			probePhotoBatch(batch, probe)
			if storage.Enabled {
				if reason := s3Verification.verifyBatch(batch, probe); reason != "" {
					fmt.Fprintf(out, "  S3 verification inconclusive: %s. Verify the configured endpoint and matching bucket; some providers return 403 for absent keys.\n", reason)
				}
			}
			for _, ref := range batch {
				counts[ref.result.status]++
				printPhotoFinding(out, ref)
			}
			return flushPhotoCheck(out)
		})
		if err != nil {
			return 2, err
		}
		fmt.Fprint(out, "  ")
		counts.summarize(out)
		if err := flushPhotoCheck(out); err != nil {
			return 2, err
		}
		for i, n := range counts {
			total[i] += n
		}
	}
	after, err := inspectPhotoCheckSnapshot(dbPath)
	if err != nil {
		return 2, err
	}
	if !os.SameFile(dbInfo, after) || dbInfo.Size() != after.Size() || !dbInfo.ModTime().Equal(after.ModTime()) {
		return 2, errors.New("data.db changed during the check; stop all writers and use a matching offline backup")
	}
	return total.finish(out), nil
}

func printPhotoFinding(out io.Writer, ref photoCheckRef) {
	if ref.result.status == photoReadable {
		return
	}
	label := [...]string{photoAbsent: "ABSENT", photoUnsafe: "UNSAFE", photoSkipped: "INFO"}[ref.result.status]
	fmt.Fprintf(out, "  %s record=%q order=%d cover=%t", label, photoCheckRecordLabel(ref.record), ref.order, ref.cover)
	if ref.key != "" {
		fmt.Fprintf(out, " key=%q", ref.key)
	}
	fmt.Fprintf(out, ": %s\n", ref.result.reason)
}

func probePhotoBatch(batch []photoCheckRef, probe photoOriginalProbe) {
	if probe == nil {
		return
	}
	jobs := make(chan *photoCheckRef)
	var workers sync.WaitGroup
	for range min(4, len(batch)) {
		workers.Go(func() {
			for ref := range jobs {
				ref.result = probe(ref.key)
			}
		})
	}
	for i := range batch {
		if batch[i].needsProbe {
			jobs <- &batch[i]
		}
	}
	close(jobs)
	workers.Wait()
}

func photoCheckComponent(s string) bool {
	return s != "" && s != "." && s != ".." && utf8.ValidString(s) &&
		!strings.ContainsAny(s, `/\?`) && !strings.ContainsFunc(s, unicode.IsControl)
}

func photoCheckRecordLabel(id string) string {
	if !photoCheckComponent(id) || strings.ContainsAny(id, "?#%@") {
		return "<invalid record ID>"
	}
	return id
}

func photoCheckRefFor(collection photoCheckCollection, id, name string, order int, cover, owned bool) photoCheckRef {
	ref := photoCheckRef{record: id, order: order, cover: cover}
	switch {
	case !owned:
		ref.result = photoCheckResult{photoSkipped, "legacy migration skips a missing or unresolved owner"}
	case name == "" || strings.ContainsAny(name, `/\`):
		ref.result = photoCheckResult{photoSkipped, "legacy migration skips an invalid filename"}
	case !photoCheckComponent(id) || !photoCheckComponent(name):
		ref.result = photoCheckResult{photoUnsafe, "record ID or filename cannot be safely probed"}
	default:
		ref.key = collection.id + "/" + id + "/" + name
		ref.needsProbe = true
	}
	return ref
}
