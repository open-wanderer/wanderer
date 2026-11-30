package util

import (
	"errors"
	"fmt"
	"io"
	"math"

	"github.com/pocketbase/pocketbase/core"
)

// ErrTrailGPXTooLarge reports that ReadTrailGPXWithLimit exceeded its bound.
var ErrTrailGPXTooLarge = errors.New("GPX exceeds maximum size")

func ReadTrailGPX(app core.App, trail *core.Record) ([]byte, error) {
	return readTrailGPX(app, trail, 0)
}

// ReadTrailGPXWithLimit reads the same stored track as ReadTrailGPX, but
// rejects a file larger than maxBytes without loading the entire file.
func ReadTrailGPXWithLimit(app core.App, trail *core.Record, maxBytes int64) ([]byte, error) {
	if maxBytes <= 0 || maxBytes == math.MaxInt64 {
		return nil, fmt.Errorf("invalid GPX read limit")
	}
	return readTrailGPX(app, trail, maxBytes)
}

func readTrailGPX(app core.App, trail *core.Record, maxBytes int64) ([]byte, error) {
	if trail == nil {
		return nil, nil
	}
	gpxName := trail.GetString("gpx")
	if gpxName == "" {
		return nil, nil
	}

	fsys, err := app.NewFilesystem()
	if err != nil {
		return nil, fmt.Errorf("open filesystem: %w", err)
	}
	defer fsys.Close()

	path := trail.BaseFilesPath() + "/" + gpxName
	reader, err := fsys.GetReader(path)
	if err != nil {
		return nil, fmt.Errorf("open gpx file %q: %w", path, err)
	}
	defer reader.Close()

	var source io.Reader = reader
	if maxBytes > 0 {
		source = io.LimitReader(source, maxBytes+1)
	}
	content, err := io.ReadAll(source)
	if err != nil {
		return nil, fmt.Errorf("read gpx file %q: %w", path, err)
	}
	if maxBytes > 0 && int64(len(content)) > maxBytes {
		return nil, ErrTrailGPXTooLarge
	}
	return content, nil
}
