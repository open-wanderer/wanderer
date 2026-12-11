package moderation

import "strings"

// excerpt flattens stored markup to one line of text. A text longer than limit
// code points is cut and ends in an ellipsis.
func excerpt(markup string, limit int) string {
	line := strings.Join(strings.Fields(PlainText(markup)), " ")
	if runes := []rune(line); len(runes) > limit {
		return string(runes[:limit]) + "…"
	}
	return line
}

func cut(value string, limit int) string {
	if runes := []rune(value); len(runes) > limit {
		return string(runes[:limit])
	}
	return value
}

// titleFrom names an object from its name, else the start of its text, else the
// name of the account.
func titleFrom(name, text, username string) string {
	switch {
	case strings.TrimSpace(name) != "":
		return cut(strings.Join(strings.Fields(name), " "), titleLimit)
	case strings.TrimSpace(text) != "":
		return excerpt(text, titleLimit)
	default:
		return cut(strings.Join(strings.Fields(username), " "), titleLimit)
	}
}
