package util

import (
	"errors"
	"testing"

	validation "github.com/go-ozzo/ozzo-validation/v4"
)

func TestTombstonedErrorIsValidationShaped(t *testing.T) {
	err := NewTombstonedError()
	if !errors.Is(err, ErrTombstoned) {
		t.Fatal("error does not match ErrTombstoned")
	}
	var invalid validation.Errors
	if !errors.As(err, &invalid) {
		t.Fatal("error can't be read as validation errors")
	}
	var code validation.Error
	if !errors.As(invalid["iri"], &code) || code.Code() != "validation_tombstoned" {
		t.Fatalf("code = %v, want validation_tombstoned", invalid["iri"])
	}
	if remoteObjectIRITaken(err, "trails") {
		t.Fatal("a locked address is treated as taken")
	}
}
