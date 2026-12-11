package moderation

import "testing"

func TestPlainText(t *testing.T) {
	for name, tc := range map[string]struct{ markup, want string }{
		"paragraphs":          {"<p>first</p><p>second</p>", "first\nsecond"},
		"line break":          {"one<br>two<br/>three", "one\ntwo\nthree"},
		"list items":          {"<ul><li>apple</li><li>pear</li></ul>", "apple\npear"},
		"headings":            {"<h2>Title</h2>text after", "Title\ntext after"},
		"link":                {`<a href="https://x.example/a">shop</a>`, "shop (https://x.example/a)"},
		"link in text":        {`<p>Buy at <a href="https://x.example/a" target="_blank">our shop</a> today</p>`, "Buy at our shop (https://x.example/a) today"},
		"label is target":     {`<a href="https://x.example/a">https://x.example/a</a>`, "https://x.example/a"},
		"label and slash":     {`<a href="https://x.example/a/">https://x.example/a</a>`, "https://x.example/a/"},
		"link in bold":        {`<a href="https://x.example"><b>bold</b> label</a>`, "bold label (https://x.example)"},
		"link without target": {`<a>just text</a>`, "just text"},
		"entities":            {"<p>a &amp; b &lt;c&gt; &quot;d&quot;</p>", `a & b <c> "d"`},
		"script dropped":      {"<p>safe</p><script>alert(1)</script><p>after</p>", "safe\nafter"},
		"no markup":           {"first line\nsecond  line", "first line\nsecond  line"},
		"markup in words":     {"<p>a <b>b</b><i>c</i> d</p>", "a bc d"},
		"empty":               {"", ""},
		"white space":         {"<p>  spaced \n out  </p>", "spaced out"},
	} {
		t.Run(name, func(t *testing.T) {
			if got := PlainText(tc.markup); got != tc.want {
				t.Errorf("PlainText(%q) = %q, want %q", tc.markup, got, tc.want)
			}
		})
	}

	t.Run("without targets a link is its label", func(t *testing.T) {
		if got := renderText(`<p>Buy at <a href="https://x.example/a">our shop</a></p>`, false); got != "Buy at our shop" {
			t.Errorf("renderText = %q, want the label only", got)
		}
	})
}
