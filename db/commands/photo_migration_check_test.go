package commands

import (
	"bytes"
	"io"
	"net/http"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase"
	"github.com/pocketbase/pocketbase/tools/security"
)

func TestPhotoMigrationModes(t *testing.T) {
	for _, tc := range []struct {
		name          string
		env           map[string]string
		check, reject bool
	}{
		{name: "unset"},
		{name: "migrate", env: map[string]string{"PHOTO_MIGRATION_MODE": "migrate"}},
		{name: "check", env: map[string]string{"PHOTO_MIGRATION_MODE": "check", "PHOTO_MIGRATION_MISSING": "fail"}, check: true},
		{name: "blank", env: map[string]string{"PHOTO_MIGRATION_MODE": "", "PHOTO_MIGRATION_MISSING": ""}},
		{name: "blank missing policy in check", env: map[string]string{"PHOTO_MIGRATION_MODE": "check", "PHOTO_MIGRATION_MISSING": ""}, check: true},
		{name: "not exact", env: map[string]string{"PHOTO_MIGRATION_MODE": " check"}, reject: true},
		{name: "ignore without check", env: map[string]string{"PHOTO_MIGRATION_MISSING": "ignore"}},
		{name: "check with ignore", env: map[string]string{"PHOTO_MIGRATION_MODE": "check", "PHOTO_MIGRATION_MISSING": "ignore"}, check: true},
		{name: "missing policy not trimmed", env: map[string]string{"PHOTO_MIGRATION_MISSING": " "}, reject: true},
		{name: "unknown missing policy", env: map[string]string{"PHOTO_MIGRATION_MISSING": "not-output"}, reject: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			check, err := PhotoMigrationCheckRequested(func(name string) (string, bool) {
				value, ok := tc.env[name]
				return value, ok
			})
			if check != tc.check || (err != nil) != tc.reject || err != nil && strings.Contains(err.Error(), "not-output") {
				t.Fatalf("check=%t, err=%v", check, err)
			}
		})
	}
}

func TestPhotoCheckFlags(t *testing.T) {
	const path = "data folder & #"
	for _, args := range [][]string{
		{"serve", "--http=0.0.0.0:8090", "--dir=" + path, "--encryptionEnv=EXISTING_KEY"},
		{"--dir", path, "serve", "--http", "127.0.0.1:8090", "--encryptionEnv", "EXISTING_KEY"},
	} {
		dir, keyEnv, err := photoCheckFlags(pocketbase.New(), args)
		if err != nil || dir != path || keyEnv != "EXISTING_KEY" {
			t.Fatalf("valid flags: dir=%q, key env=%q, err=%v", dir, keyEnv, err)
		}
	}
	for _, args := range [][]string{
		{"migrate", "up"}, {"serve", "--dri=not-output"}, {"serve", "--dir"},
		{"serve", "--dir", "--encryptionEnv"}, {"serve", "--dir="},
		{"serve", "--dir=db?mode=ro"}, {"serve", "--dir=file:db"},
	} {
		if _, _, err := photoCheckFlags(pocketbase.New(), args); err == nil || strings.Contains(err.Error(), "not-output") {
			t.Fatalf("unsafe arguments accepted or echoed: %v", err)
		}
	}
}

type failedPhotoCheckOutput struct{}

func (failedPhotoCheckOutput) Write([]byte) (int, error) { return 0, io.ErrClosedPipe }

func TestPhotoCheckOutputFailure(t *testing.T) {
	var diagnosis bytes.Buffer
	code := RunPhotoMigrationCheck(t.Context(), pocketbase.New(), []string{"serve", "--dir=" + t.TempDir()}, failedPhotoCheckOutput{}, &diagnosis)
	if code != 2 || diagnosis.String() != "Photo migration check incomplete: could not write the diagnosis\n" {
		t.Fatalf("output failure must stop the check without disclosing driver errors: %d, %q", code, diagnosis.String())
	}
}

func TestPhotoCheckSettingsWire(t *testing.T) {
	const key = "a synthetic check settings key!!"
	plain := []byte(`{"s3":{"enabled":true,"endpoint":"https://example.test","bucket":"my-bucket","accessKey":"test","secret":"not-output","forcePathStyle":true}}`)
	wire, err := security.Encrypt(plain, key)
	if err != nil {
		t.Fatal(err)
	}
	for _, raw := range [][]byte{plain, []byte(wire)} {
		s3, err := decodePhotoCheckSettings(raw, key)
		if err != nil || !s3.Enabled || s3.Endpoint != "https://example.test" || !s3.ForcePathStyle || s3.Bucket != "my-bucket" || s3.Secret != "not-output" {
			t.Fatal("stored S3 settings not loaded")
		}
	}
	for _, raw := range []string{wire + "broken", "YQ==", "null"} {
		if _, err := decodePhotoCheckSettings([]byte(raw), key); err == nil || strings.Contains(err.Error(), key) {
			t.Fatal("bad wire was accepted or disclosed")
		}
	}
	if _, err := decodePhotoCheckSettings([]byte(wire), strings.Repeat("x", 32)); err == nil {
		t.Fatal("wrong encryption key was accepted")
	}
}

func TestPhotoCheckS3Failures(t *testing.T) {
	for _, tc := range []struct {
		status int
		wire   string
		want   photoCheckStatus
		reason string
	}{
		{404, "<Error><Code>NoSuchKey</Code><Message>not-output</Message></Error>", photoAbsent, "NoSuchKey"},
		{404, "<Error><Code>NoSuchBucket</Code></Error>", photoUnsafe, "bucket does not exist"},
		{404, "<Error><Code>NotFound</Code></Error>", photoUnsafe, "ambiguous"},
		{404, "<html>not-output</html>", photoUnsafe, "ambiguous"},
		{404, "<Error><Code>NoSuchKey</Code><Message>" + strings.Repeat("x", 8192) + "</Message></Error>", photoUnsafe, "ambiguous"},
		{403, "<Error><Code>NoSuchKey</Code></Error>", photoUnsafe, "refused access"},
		{503, "<Error><Code>NoSuchKey</Code></Error>", photoUnsafe, "service error"},
		{301, "", photoUnsafe, "unexpected"},
		{200, "", photoUnsafe, "empty"},
	} {
		resp := &http.Response{StatusCode: tc.status, Body: io.NopCloser(strings.NewReader(tc.wire))}
		got := classifyPhotoS3Response(resp)
		if got.status != tc.want || !strings.Contains(got.reason, tc.reason) || strings.Contains(got.reason, "not-output") {
			t.Fatalf("status %d: %#v", tc.status, got)
		}
	}
}

func TestPhotoCheckFindings(t *testing.T) {
	collection := photoCheckCollection{name: "trails", id: "collectionid"}
	found := photoCheckRefFor(collection, "abc123", "photo.png", 2, true, true)
	if !found.needsProbe || found.key != "collectionid/abc123/photo.png" {
		t.Fatal("did not preserve the exact original key")
	}
	found.result = photoCheckResult{photoAbsent, "test"}
	var out bytes.Buffer
	printPhotoFinding(&out, found)
	if !strings.Contains(out.String(), `ABSENT record="abc123" order=2 cover=true key="collectionid/abc123/photo.png"`) {
		t.Fatal(out.String())
	}
	for _, tc := range []struct {
		id, name string
		owned    bool
		want     photoCheckStatus
	}{
		{"abc123", "photo.png", false, photoSkipped},
		{"abc123", "/unexpected/name.png", true, photoSkipped},
		{"abc123", "photo.png?signature=not-output", true, photoUnsafe},
		{"abc123", "..", true, photoUnsafe},
		{"../abc123", "photo.png", true, photoUnsafe},
	} {
		got := photoCheckRefFor(collection, tc.id, tc.name, 0, false, tc.owned)
		if got.needsProbe || got.key != "" || got.result.status != tc.want {
			t.Fatalf("unsafe or legacy-skipped reference: %#v", got)
		}
	}
	out.Reset()
	if code := (photoCheckTotals{photoAbsent: 2}).finish(&out); code != 1 || !strings.Contains(out.String(), "does not establish individual missing originals") {
		t.Fatalf("all-absent storage was treated as usable: %d, %s", code, &out)
	}
	for _, counts := range []photoCheckTotals{{photoSkipped: 2}, {photoReadable: 1, photoSkipped: 2}} {
		out.Reset()
		if code := counts.finish(&out); code != 0 || !strings.Contains(out.String(), "Skipped references will not migrate when the legacy photo fields are removed. Their originals were not probed.") {
			t.Fatalf("informational skips must disclose lost references without failing the check: %d, %s", code, &out)
		}
	}
}

func TestPhotoS3VerificationOnce(t *testing.T) {
	for _, tc := range []struct {
		name      string
		reply     photoCheckResult
		want      photoCheckStatus
		complaint string
	}{
		{"confirmed", photoCheckResult{photoAbsent, "S3 reported NoSuchKey"}, photoReadable, ""},
		{"catch-all", photoCheckResult{status: photoReadable}, photoUnsafe, "was readable"},
		{"denial", photoCheckResult{photoUnsafe, "S3 refused access"}, photoUnsafe, "refused access"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var v photoS3Verification
			var calls int
			probe := func(key string) photoCheckResult {
				calls++
				if !strings.HasPrefix(key, "collection/first/.wanderer-photo-check-") {
					t.Fatalf("unexpected verification key %q", key)
				}
				return tc.reply
			}
			absent := photoCheckRef{result: photoCheckResult{photoAbsent, "original is missing"}}
			unsafe := photoCheckRef{result: photoCheckResult{photoUnsafe, "original refused access"}}
			if msg := v.verifyBatch([]photoCheckRef{absent, unsafe}, probe); calls != 0 || msg != "" {
				t.Fatalf("negative-only batch caused verification: %q", msg)
			}
			readable := photoCheckRef{key: "collection/first/file.png", result: photoCheckResult{status: photoReadable}}
			batch := []photoCheckRef{absent, readable, unsafe}
			later := []photoCheckRef{{key: "collection/second/another.png", result: photoCheckResult{status: photoReadable}}}
			msg := v.verifyBatch(batch, probe)
			if tc.complaint == "" && msg != "" || !strings.Contains(msg, tc.complaint) {
				t.Fatalf("unexpected diagnostic %q", msg)
			}
			if msg := v.verifyBatch(later, probe); calls != 1 || msg != "" {
				t.Fatalf("verification not one-time: %d calls, %q", calls, msg)
			}
			if batch[0].result != absent.result || batch[1].result.status != tc.want ||
				batch[2].result != unsafe.result || later[0].result.status != tc.want {
				t.Fatalf("verification did not preserve classifications: %v and %v", batch, later)
			}
		})
	}
}

func TestPhotoS3ArtificialNameCollision(t *testing.T) {
	const artificial = ".wanderer-photo-check-collision"
	names := make([]string, 66)
	names[0], names[len(names)-1] = "file.png", artificial
	ref := photoCheckRef{key: "collection/first/file.png", legacyNames: names}
	reason := verifyS3PhotoPrefix(ref, func(string) photoCheckResult {
		t.Fatal("a referenced name must never be used as an absent-key probe")
		return photoCheckResult{}
	}, artificial)
	if !strings.Contains(reason, "collides") {
		t.Fatalf("expected a collision failure, got %q", reason)
	}
}
