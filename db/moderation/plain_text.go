package moderation

import (
	"strings"

	htmlparser "golang.org/x/net/html"
)

// lineBreakTags start and end a line of text.
var lineBreakTags = map[string]bool{
	"p": true, "div": true, "li": true, "ul": true, "ol": true, "blockquote": true, "pre": true,
	"h1": true, "h2": true, "h3": true, "h4": true, "h5": true, "h6": true, "tr": true, "hr": true,
}

// PlainText turns stored markup into text. Blocks and list items become lines,
// and a link is written as "label (address)" so a reader sees where it points.
// A text without markup comes back as it is. Nothing of the result is markup:
// it is meant for a place that shows text only.
func PlainText(markup string) string {
	return renderText(markup, true)
}

// renderText is PlainText; without targets a link is written as its label only,
// which is how two texts are told apart from two that differ in a link alone.
func renderText(markup string, targets bool) string {
	tokens := htmlparser.NewTokenizer(strings.NewReader(markup))
	var (
		out     strings.Builder
		label   strings.Builder
		href    string
		inLink  bool
		skip    string
		hasTags bool
		raw     strings.Builder
	)

	startLine := func() {
		text := out.String()
		if text != "" && !strings.HasSuffix(text, "\n") {
			out.WriteByte('\n')
		}
	}
	write := func(text string) {
		target := &out
		if inLink {
			target = &label
		}
		collapsed := collapseSpace(text)
		if collapsed == "" {
			return
		}
		current := target.String()
		if collapsed[0] == ' ' && (current == "" || strings.HasSuffix(current, " ") || strings.HasSuffix(current, "\n")) {
			collapsed = collapsed[1:]
		}
		target.WriteString(collapsed)
	}
	endLink := func() {
		text := strings.TrimSpace(label.String())
		label.Reset()
		inLink = false
		switch {
		case href == "" || href == "#":
			write(text)
		case !targets:
			write(text)
		case text == "" || sameAddress(text, href):
			write(href)
		default:
			write(text + " (" + href + ")")
		}
		href = ""
	}

	for {
		kind := tokens.Next()
		if kind == htmlparser.ErrorToken {
			break
		}
		token := tokens.Token()
		switch kind {
		case htmlparser.TextToken:
			raw.WriteString(token.Data)
			if skip == "" {
				write(token.Data)
			}
		case htmlparser.StartTagToken, htmlparser.SelfClosingTagToken:
			hasTags = true
			switch {
			case token.Data == "script" || token.Data == "style":
				if kind == htmlparser.StartTagToken {
					skip = token.Data
				}
			case token.Data == "br" && inLink:
				label.WriteByte(' ')
			case token.Data == "br":
				out.WriteByte('\n')
			case token.Data == "a" && kind == htmlparser.StartTagToken:
				if inLink {
					endLink()
				}
				inLink, href = true, ""
				for _, attribute := range token.Attr {
					if attribute.Key == "href" {
						href = strings.TrimSpace(attribute.Val)
					}
				}
			case lineBreakTags[token.Data]:
				if inLink {
					endLink()
				}
				startLine()
			}
		case htmlparser.EndTagToken:
			hasTags = true
			switch {
			case token.Data == skip:
				skip = ""
			case token.Data == "a" && inLink:
				endLink()
			case lineBreakTags[token.Data]:
				if inLink {
					endLink()
				}
				startLine()
			}
		}
	}
	if inLink {
		endLink()
	}
	if !hasTags {
		return raw.String()
	}
	lines := strings.Split(out.String(), "\n")
	for i, line := range lines {
		lines[i] = strings.TrimSpace(line)
	}
	return strings.TrimSpace(strings.Join(lines, "\n"))
}

// collapseSpace replaces every run of white space with one space, the way a
// browser lays out markup.
func collapseSpace(text string) string {
	var out strings.Builder
	space := false
	for _, r := range text {
		switch r {
		case ' ', '\t', '\n', '\r', '\f':
			space = true
		default:
			if space {
				out.WriteByte(' ')
				space = false
			}
			out.WriteRune(r)
		}
	}
	if space {
		out.WriteByte(' ')
	}
	return out.String()
}

func sameAddress(label, href string) bool {
	return strings.EqualFold(strings.TrimRight(label, "/"), strings.TrimRight(href, "/"))
}
