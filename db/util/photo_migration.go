package util

import "errors"

const PhotoMigrationMissingEnv = "PHOTO_MIGRATION_MISSING"

func PhotoMigrationIgnoreMissing(value string) (bool, error) {
	switch value {
	case "", "fail":
		return false, nil
	case "ignore":
		return true, nil
	default:
		return false, errors.New("PHOTO_MIGRATION_MISSING must be fail or ignore (default when empty or unset)")
	}
}
