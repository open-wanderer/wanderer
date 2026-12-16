package util

import (
	"errors"
	"fmt"
	"strings"

	validation "github.com/go-ozzo/ozzo-validation/v4"
	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// ErrTombstoned marks an object whose address is locked: no ingest path may
// store a record for it.
var ErrTombstoned = errors.New("object was removed by a moderator")

// TombstonedError is validation-shaped so loops that skip invalid children
// keep going, and it carries a code other than validation_not_unique so the
// retry of a parallel insert does not start.
type TombstonedError struct{ validation.Errors }

func (TombstonedError) Is(target error) bool { return target == ErrTombstoned }

func (e TombstonedError) Unwrap() error { return ErrTombstoned }

// As lets errors.As read the validation errors, which is how the callers
// that skip an invalid child recognise this error.
func (e TombstonedError) As(target any) bool {
	if invalid, ok := target.(*validation.Errors); ok {
		*invalid = e.Errors
		return true
	}
	return false
}

func NewTombstonedError() error {
	return TombstonedError{validation.Errors{
		"iri": validation.NewError("validation_tombstoned", ErrTombstoned.Error()),
	}}
}

// IsTombstoned reports whether iri is locked. An empty address never is.
func IsTombstoned(app core.App, iri string) (bool, error) {
	if iri == "" {
		return false, nil
	}
	var count int
	err := app.DB().NewQuery("SELECT COUNT(*) FROM tombstones WHERE iri = {:iri}").
		Bind(dbx.Params{"iri": iri}).Row(&count)
	return count > 0, err
}

// RefuseIfTombstoned returns NewTombstonedError for a locked address. A
// lookup that fails is returned as it is, so the caller stops as well.
func RefuseIfTombstoned(app core.App, iri string) error {
	locked, err := IsTombstoned(app, iri)
	if err != nil {
		return err
	}
	if locked {
		return NewTombstonedError()
	}
	return nil
}

// TombstonedIRIs returns which of iris are locked, with a query per 150
// addresses.
func TombstonedIRIs(app core.App, iris []string) (map[string]bool, error) {
	locked := map[string]bool{}
	for _, chunk := range stringChunks(UniqueNonEmptyStrings(iris), 150) {
		params := dbx.Params{}
		placeholders := make([]string, len(chunk))
		for i, iri := range chunk {
			key := fmt.Sprintf("iri_%d", i)
			params[key] = iri
			placeholders[i] = "{:" + key + "}"
		}
		var found []string
		err := app.DB().NewQuery("SELECT iri FROM tombstones WHERE iri IN (" + strings.Join(placeholders, ",") + ")").
			Bind(params).Column(&found)
		if err != nil {
			return nil, err
		}
		for _, iri := range found {
			locked[iri] = true
		}
	}
	return locked, nil
}
