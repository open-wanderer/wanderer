package moderation

import (
	"strings"

	htmlparser "golang.org/x/net/html"
)

// excerpt flattens stored markup to one line of text of at most limit code
// points. Whatever the markup contains comes back as plain text.
func excerpt(markup string, limit int) string {
	tokens := htmlparser.NewTokenizer(strings.NewReader(markup))
	var text strings.Builder
	for {
		switch tokens.Next() {
		case htmlparser.ErrorToken:
			return cut(strings.Join(strings.Fields(text.String()), " "), limit)
		case htmlparser.TextToken:
			text.Write(tokens.Text())
		default:
			text.WriteByte(' ')
		}
	}
}

func cut(value string, limit int) string {
	if runes := []rune(value); len(runes) > limit {
		return string(runes[:limit])
	}
	return value
}
