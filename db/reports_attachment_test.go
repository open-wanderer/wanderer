package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"image"
	"image/color"
	"image/gif"
	"image/jpeg"
	"image/png"
	"io/fs"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/textproto"
	"path/filepath"
	"strings"
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

func reportImage() image.Image {
	img := image.NewRGBA(image.Rect(0, 0, 64, 48))
	for x := 0; x < 64; x++ {
		for y := 0; y < 48; y++ {
			img.Set(x, y, color.RGBA{R: uint8(x * 4), G: uint8(y * 5), B: 120, A: 255})
		}
	}
	return img
}

func reportJPEGBytes(t *testing.T) []byte {
	t.Helper()
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, reportImage(), nil); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func reportPNGBytes(t *testing.T) []byte {
	t.Helper()
	var buf bytes.Buffer
	if err := png.Encode(&buf, reportImage()); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func reportGIFBytes(t *testing.T) []byte {
	t.Helper()
	var buf bytes.Buffer
	if err := gif.Encode(&buf, reportImage(), nil); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

// reportWebPBytes is a lossless WebP image of one pixel.
func reportWebPBytes(t *testing.T) []byte {
	t.Helper()
	data, err := base64.StdEncoding.DecodeString("UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==")
	if err != nil {
		t.Fatal(err)
	}
	return data
}

// reportPostParts sends a report with any number of file parts.
func (w *reportWorld) reportPostParts(token string, fields map[string]string, files ...*reportFile) (int, []byte) {
	w.t.Helper()
	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	for name, value := range fields {
		if err := writer.WriteField(name, value); err != nil {
			w.t.Fatal(err)
		}
	}
	for _, file := range files {
		if file == nil {
			continue
		}
		header := textproto.MIMEHeader{}
		header.Set("Content-Disposition", `form-data; name="`+file.field+`"; filename="`+file.name+`"`)
		header.Set("Content-Type", file.contentType)
		part, err := writer.CreatePart(header)
		if err != nil {
			w.t.Fatal(err)
		}
		if _, err := part.Write(file.data); err != nil {
			w.t.Fatal(err)
		}
	}
	if err := writer.Close(); err != nil {
		w.t.Fatal(err)
	}
	request := httptest.NewRequest(http.MethodPost, "/api/collections/reports/records", &body)
	request.Header.Set("Content-Type", writer.FormDataContentType())
	if token != "" {
		request.Header.Set("Authorization", token)
	}
	response := httptest.NewRecorder()
	w.api.mux.ServeHTTP(response, request)
	return response.Code, response.Body.Bytes()
}

// reportStoredFiles lists the files below the storage folder of the reports
// collection.
func (w *reportWorld) reportStoredFiles() []string {
	w.t.Helper()
	return storedReportFiles(w.t, w.f.app)
}

// storedReportFiles lists the files the reports collection keeps in storage.
func storedReportFiles(t *testing.T, app core.App) []string {
	t.Helper()
	collection, err := app.FindCollectionByNameOrId("reports")
	if err != nil {
		t.Fatal(err)
	}
	var files []string
	root := filepath.Join(app.DataDir(), "storage", collection.Id)
	err = filepath.WalkDir(root, func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			if path == root {
				return nil
			}
			return err
		}
		// The local driver keeps a metadata file next to every stored file.
		if !entry.IsDir() && !strings.HasSuffix(path, ".attrs") {
			files = append(files, path)
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return files
}

// reportAttachmentCode returns data.attachment.code of an answer.
func reportAttachmentCode(t *testing.T, body []byte) string {
	t.Helper()
	var answer struct {
		Data map[string]struct {
			Code string `json:"code"`
		} `json:"data"`
	}
	if err := json.Unmarshal(body, &answer); err != nil {
		t.Fatalf("%s: %v", body, err)
	}
	return answer.Data["attachment"].Code
}

func TestReportAttachmentTypes(t *testing.T) {
	w := newReportWorld(t)
	token := w.api.token(w.a)
	svg := []byte(`<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><script>alert(1)</script></svg>`)
	html := []byte(`<!DOCTYPE html><html><body><script>alert(1)</script></body></html>`)
	heic := append([]byte("\x00\x00\x00\x18ftypheic\x00\x00\x00\x00mif1heic"), bytes.Repeat([]byte{0}, 64)...)

	categories := []string{"spam", "illegal", "harassment", "sexual", "other"}
	post := func(i int, file *reportFile) (int, []byte) {
		trail := w.publicTrail(w.b, "trail")
		fields := reportTrailFields(trail)
		fields["category"] = categories[i%len(categories)]
		return w.reportPostParts(token, fields, file)
	}

	accepted := []struct {
		name string
		file *reportFile
	}{
		{"jpeg", &reportFile{"attachment", "photo.jpg", "image/jpeg", reportJPEGBytes(t)}},
		{"png", &reportFile{"attachment", "photo.png", "image/png", reportPNGBytes(t)}},
		{"webp", &reportFile{"attachment", "photo.webp", "image/webp", reportWebPBytes(t)}},
		{"png with an unusual name", &reportFile{"attachment", "my photo (1) ünï.PNG", "image/png", reportPNGBytes(t)}},
		{"png with a wrong declared type", &reportFile{"attachment", "photo.bin", "application/octet-stream", reportPNGBytes(t)}},
	}
	for i, request := range accepted {
		if status, body := post(i, request.file); status != http.StatusOK {
			t.Errorf("%s = %d: %s", request.name, status, body)
		}
	}
	if status, body := post(0, nil); status != http.StatusOK {
		t.Errorf("no attachment = %d: %s", status, body)
	}
	stored, files := len(w.reportRows()), len(w.reportStoredFiles())
	if stored != len(accepted)+1 || files != len(accepted) {
		t.Fatalf("%d rows and %d files after the accepted ones, want %d and %d", stored, files, len(accepted)+1, len(accepted))
	}

	refused := []struct {
		name string
		file *reportFile
	}{
		{"svg named png", &reportFile{"attachment", "photo.png", "image/png", svg}},
		{"svg file", &reportFile{"attachment", "photo.svg", "image/svg+xml", svg}},
		{"svg declared as jpeg", &reportFile{"attachment", "photo.jpg", "image/jpeg", svg}},
		{"html named jpg", &reportFile{"attachment", "photo.jpg", "image/jpeg", html}},
		{"gif", &reportFile{"attachment", "photo.gif", "image/gif", reportGIFBytes(t)}},
		{"gif named png", &reportFile{"attachment", "photo.png", "image/png", reportGIFBytes(t)}},
		{"heic", &reportFile{"attachment", "photo.heic", "image/heic", heic}},
		{"heic named jpg", &reportFile{"attachment", "photo.jpg", "image/jpeg", heic}},
		{"empty named png", &reportFile{"attachment", "photo.png", "image/png", []byte{}}},
	}
	for i, request := range refused {
		status, body := post(i, request.file)
		if status != http.StatusBadRequest {
			t.Errorf("%s = %d: %s", request.name, status, body)
			continue
		}
		if code := reportAttachmentCode(t, body); code != "validation_invalid_mime_type" && request.name != "empty named png" {
			t.Errorf("%s: code %q: %s", request.name, code, body)
		}
	}
	if got := len(w.reportRows()); got != stored {
		t.Errorf("%d rows, want %d: a refused attachment stored a report", got, stored)
	}
	if got := len(w.reportStoredFiles()); got != files {
		t.Errorf("%d files, want %d: a refused attachment left a file", got, files)
	}
}

func TestReportAttachmentSize(t *testing.T) {
	w := newReportWorld(t)
	token := w.api.token(w.a)
	pad := func(size int) []byte {
		data := reportPNGBytes(t)
		return append(data, make([]byte, size-len(data))...)
	}

	trail := w.publicTrail(w.b, "trail")
	exact := &reportFile{"attachment", "big.png", "image/png", pad(10 << 20)}
	if status, body := w.reportPostParts(token, reportTrailFields(trail), exact); status != http.StatusOK {
		t.Fatalf("an image of exactly 10 MB = %d: %s", status, body)
	}
	files := w.reportStoredFiles()
	if len(files) != 1 {
		t.Fatalf("%d files, want 1", len(files))
	}

	other := w.publicTrail(w.b, "other")
	over := &reportFile{"attachment", "bigger.png", "image/png", pad(10<<20 + 1)}
	status, body := w.reportPostParts(token, reportTrailFields(other), over)
	if status != http.StatusBadRequest || reportAttachmentCode(t, body) != "validation_file_size_limit" {
		t.Errorf("an image of one byte more = %d: %.300s", status, body)
	}
	if got := len(w.reportRows()); got != 1 {
		t.Errorf("%d rows, want 1", got)
	}
	if got := len(w.reportStoredFiles()); got != 1 {
		t.Errorf("%d files, want 1", got)
	}
}

func TestReportAttachmentParts(t *testing.T) {
	w := newReportWorld(t)
	token := w.api.token(w.a)
	trail := w.publicTrail(w.b, "trail")
	first := &reportFile{"attachment", "one.png", "image/png", reportPNGBytes(t)}
	second := &reportFile{"attachment", "two.jpg", "image/jpeg", reportJPEGBytes(t)}

	status, body := w.reportPostParts(token, reportTrailFields(trail), first, second)
	rows, files := len(w.reportRows()), len(w.reportStoredFiles())
	t.Logf("two attachments answer %d with %d rows and %d files", status, rows, files)
	switch {
	case status == http.StatusBadRequest:
		if rows != 0 || files != 0 {
			t.Errorf("refused, but %d rows and %d files: %s", rows, files, body)
		}
	case status == http.StatusOK:
		if rows != 1 || files != 1 {
			t.Errorf("%d rows and %d files, want 1 and 1", rows, files)
		}
	default:
		t.Errorf("two attachments = %d: %s", status, body)
	}
}

func TestReportAttachmentRefusedLeavesNoFile(t *testing.T) {
	w := newReportWorld(t)
	token := w.api.token(w.a)
	trail := w.publicTrail(w.b, "trail")
	image := func() *reportFile {
		return &reportFile{"attachment", "photo.png", "image/png", reportPNGBytes(t)}
	}

	if status, body := w.reportPostParts(token, reportTrailFields(trail), image()); status != http.StatusOK {
		t.Fatalf("first report = %d: %s", status, body)
	}
	if got := len(w.reportStoredFiles()); got != 1 {
		t.Fatalf("%d files, want 1", got)
	}

	hidden := w.f.save("trails", map[string]any{"name": "hidden", "author": w.b.Id, "public": false})
	own := w.publicTrail(w.a, "own")
	refusals := map[string]map[string]string{
		"duplicate":       reportTrailFields(trail),
		"unavailable":     reportTrailFields(hidden),
		"own content":     reportTrailFields(own),
		"unknown target":  {"target_kind": "trail", "target_id": "aaaaaaaaaaaaaaa", "category": "spam", "comment": "x"},
		"no comment":      {"target_kind": "trail", "target_id": trail.Id, "category": "other"},
		"outside the set": {"target_kind": "trail", "target_id": trail.Id, "category": "rude", "comment": "x"},
	}
	for name, fields := range refusals {
		if status, body := w.reportPostParts(token, fields, image()); status != http.StatusBadRequest {
			t.Errorf("%s = %d: %s", name, status, body)
		}
		if got := len(w.reportStoredFiles()); got != 1 {
			t.Errorf("%s left %d files, want 1", name, got)
		}
	}

	w.reportSeed(w.a, 18, 0, "open")
	if status, body := w.reportPostParts(token, map[string]string{"target_kind": "trail", "target_id": trail.Id,
		"category": "other", "comment": "last"}, image()); status != http.StatusOK {
		t.Fatalf("the 20th report of the hour = %d: %s", status, body)
	}
	status, body := w.reportPostParts(token, map[string]string{"target_kind": "trail", "target_id": trail.Id,
		"category": "illegal", "comment": "too many"}, image())
	if status != http.StatusBadRequest || reportAnswerCode(t, body) != "report_rate_limited" {
		t.Errorf("capped = %d: %s", status, body)
	}
	if got := len(w.reportStoredFiles()); got != 2 {
		t.Errorf("a capped request left files: %d, want 2", got)
	}
}

func TestReportAttachmentAccess(t *testing.T) {
	w := newReportWorld(t)
	reporter, author, other := w.api.token(w.a), w.api.token(w.b), w.api.token(w.c)
	superuser := w.superuserToken()
	trail := w.publicTrail(w.b, "trail")

	data := reportPNGBytes(t)
	status, body := w.reportPostParts(reporter, reportTrailFields(trail),
		&reportFile{"attachment", "evidence.png", "image/png", data})
	if status != http.StatusOK {
		t.Fatalf("report = %d: %s", status, body)
	}
	row := w.reportRows()[0]
	name := row.GetString("attachment")
	if name == "" {
		t.Fatal("no attachment name stored")
	}
	path := "/api/files/reports/" + row.Id + "/" + name
	unknown := "/api/files/reports/aaaaaaaaaaaaaaa/" + name

	fileToken := func(auth string) string {
		t.Helper()
		status, body := w.api.do(http.MethodPost, "/api/files/token", auth, nil)
		if status != http.StatusOK {
			t.Fatalf("file token = %d: %s", status, body)
		}
		var answer struct {
			Token string `json:"token"`
		}
		if err := json.Unmarshal(body, &answer); err != nil {
			t.Fatal(err)
		}
		return answer.Token
	}

	viewers := []struct{ name, auth string }{
		{"anonymous", ""},
		{"reporter", reporter},
		{"author", author},
		{"another user", other},
	}
	for _, viewer := range viewers {
		withToken := []string{""}
		if viewer.auth != "" {
			withToken = append(withToken, fileToken(viewer.auth))
		} else {
			withToken = append(withToken, "not-a-token")
		}
		for _, token := range withToken {
			suffix := ""
			if token != "" {
				suffix = "?token=" + token
			}
			gotStatus, got := w.api.do(http.MethodGet, path+suffix, viewer.auth, nil)
			wantStatus, want := w.api.do(http.MethodGet, unknown+suffix, viewer.auth, nil)
			if gotStatus != http.StatusNotFound && gotStatus != http.StatusForbidden {
				t.Errorf("%s (token %v) = %d, want 404 or 403", viewer.name, token != "", gotStatus)
			}
			if gotStatus != wantStatus || !bytes.Equal(got, want) {
				t.Errorf("%s (token %v): %d %s differs from an unknown report: %d %s", viewer.name, token != "", gotStatus, got, wantStatus, want)
			}
			if bytes.Contains(got, data[:16]) {
				t.Errorf("%s received the image", viewer.name)
			}
		}
	}

	t.Run("a superuser reads it", func(t *testing.T) {
		token := fileToken(superuser)
		status, got := w.api.do(http.MethodGet, path+"?token="+token, "", nil)
		if status != http.StatusOK || !bytes.Equal(got, data) {
			t.Fatalf("superuser with a file token = %d, %d bytes, want 200 and %d bytes", status, len(got), len(data))
		}
		status, got = w.api.do(http.MethodGet, path+"?thumb=100x100&token="+token, "", nil)
		if status != http.StatusOK || len(got) == 0 || strings.HasPrefix(string(got), `{"`) {
			t.Errorf("thumbnail for a superuser = %d: %.100s", status, got)
		}
	})
}
