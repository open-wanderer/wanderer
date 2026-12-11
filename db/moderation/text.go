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
