"""An issue of This Week in Mojo as it is published: its title, the
Markdown an editor reads (`issue_markdown`), and the HTML the console
serves at /weekly/<week> and in /weekly/feed.xml (`markdown_html`).

`markdown_html` converts only the Markdown the issue is written in, by
the pipeline and by the editor (`issue_text`): `#`, `##` and `###`
headings, paragraphs, `- ` bullets, `[text](url)` links, `**bold**`,
`*italics*` and `` `code` `` spans. Everything else is text, escaped. The
model's bullets can't add links (the prompt forbids them, and `[`, `]` in a
repository's description are replaced), so every link in an issue comes
from a fact or from the editor.
"""

from draft import week_words


comptime TITLE = "This Week in Mojo"


def issue_title(start: Int64) -> String:
    """`This Week in Mojo: Nov 30 to Dec 6, 2026`."""
    return String(TITLE, ": ", week_words(start))


def issue_markdown(
    modular: String, ecosystem: String, spotlight: String = "", blogs: String = ""
) -> String:
    """The issue's body: the modular section (`draft.render_body`), the
    spotlight (`spotlight.spotlight_markdown`) when the week has one, the
    ecosystem section (`ecosystem.ecosystem_markdown`), then the blogs'
    posts (`blogs.blogs_markdown`) when the week has some."""
    var out = String(modular.rstrip("\n"), "\n\n")
    if spotlight.byte_length() > 0:
        out += String(spotlight.rstrip("\n"), "\n\n")
    out += String(ecosystem.rstrip("\n"), "\n")
    if blogs.byte_length() > 0:
        out += String("\n", blogs.rstrip("\n"), "\n")
    return out^


def html_text(s: String) -> String:
    """`s` with `&`, `<`, `>`, `"` and `'` escaped."""
    var out = String()
    for cp in s.codepoint_slices():
        match cp:
            case "&":
                out += "&amp;"
            case "<":
                out += "&lt;"
            case ">":
                out += "&gt;"
            case '"':
                out += "&quot;"
            case "'":
                out += "&#39;"
            case _:
                out += cp
    return out^


def _find_int(s: String, what: String, start: Int) -> Int:
    """The byte offset of `what` in `s` at or after `start`, or -1."""
    var b = s.as_bytes()
    var w = what.as_bytes()
    var n = len(b)
    var m = len(w)
    var i = start
    while i + m <= n:
        var ok = True
        for k in range(m):
            if b[i + k] != w[k]:
                ok = False
                break
        if ok:
            return i
        i += 1
    return -1


def _word_byte(c: UInt8) -> Bool:
    """A letter, a digit, `_` or a byte of a longer character."""
    return (
        (c >= UInt8(ord("a")) and c <= UInt8(ord("z")))
        or (c >= UInt8(ord("A")) and c <= UInt8(ord("Z")))
        or (c >= UInt8(ord("0")) and c <= UInt8(ord("9")))
        or c == UInt8(ord("_"))
        or c >= 128
    )


def _emphasis_end(b: Span[UInt8, _], i: Int, stars: Int) -> Int:
    """Where the `stars` (1 or 2) that close the ones at `i` are, or -1 when
    those open nothing. They hug the text on its side and don't touch a
    word on the other, so `2 * 3`, `a*b*c` and `*args and **kwargs` stay as
    they are."""
    var star = UInt8(ord("*"))
    var n = len(b)
    var start = i + stars
    if start >= n or b[start] == star or b[start] == UInt8(ord(" ")):
        return -1
    if i > 0 and (_word_byte(b[i - 1]) or b[i - 1] == star):
        return -1
    var j = start + 1
    while j + stars <= n:
        if b[j] == star:
            var run = 1
            while j + run < n and b[j + run] == star:
                run += 1
            if (
                run == stars
                and b[j - 1] != UInt8(ord(" "))
                and (j + run >= n or not _word_byte(b[j + run]))
            ):
                return j
            j += run
        else:
            j += 1
    return -1


def inline_html(s: String) -> String:
    """One line of the issue's Markdown as HTML: `` `code` ``, `**bold**`,
    `*italics*` and `[text](url)`, the rest escaped. An unclosed `` ` ``,
    `*` or `[` is text."""
    return _inline[True](s)


def inline_text(s: String) -> String:
    """What a reader sees of `inline_html(s)`: the words, without the marks
    or the links' URLs, and not escaped."""
    return _inline[False](s)


def _plain[html: Bool](s: String) -> String:
    return html_text(s) if html else s


def _tagged[html: Bool](tag: String, body: String) -> String:
    return String("<", tag, ">", body, "</", tag, ">") if html else body


def _inline[html: Bool](s: String) -> String:
    var out = String()
    var b = s.as_bytes()
    var n = len(b)
    var i = 0
    var plain = 0
    while i < n:
        var c = b[i]
        if c == UInt8(ord("`")):
            var close = _find_int(s, "`", i + 1)
            if close > i:
                out += _plain[html](String(s[byte=plain:i]))
                out += _tagged[html]("code", _plain[html](String(s[byte=i + 1 : close])))
                i = close + 1
                plain = i
                continue
        elif c == UInt8(ord("*")):
            var stars = 2 if i + 1 < n and b[i + 1] == c else 1
            var close = _emphasis_end(b, i, stars)
            if close > 0:
                var tag = "strong" if stars == 2 else "em"
                out += _plain[html](String(s[byte=plain:i]))
                out += _tagged[html](tag, _inline[html](String(s[byte = i + stars : close])))
                i = close + stars
                plain = i
                continue
            i += stars
            continue
        elif c == UInt8(ord("[")):
            var mid = _find_int(s, "](", i + 1)
            if mid > i:
                var close = _find_int(s, ")", mid + 2)
                if close > mid:
                    out += _plain[html](String(s[byte=plain:i]))
                    var label = String(s[byte=i + 1 : mid])
                    var url = String(s[byte=mid + 2 : close])
                    if html:
                        out += String("<a href=\"", html_text(url), "\">", _inline[html](label), "</a>")
                    else:
                        out += _inline[html](label)
                    i = close + 1
                    plain = i
                    continue
        i += 1
    out += _plain[html](String(s[byte=plain:n]))
    return out^


def markdown_html(md: String) -> String:
    """The issue's Markdown as HTML (see the module's docstring for what is
    converted)."""
    var out = String()
    var para = String()
    var in_list = False

    for line in md.split("\n"):
        var l = String(line).rstrip()
        var is_item = l.startswith("- ")
        var is_head = l.startswith("#")
        if l.byte_length() == 0 or is_item or is_head:
            if para.byte_length() > 0:
                out += String("<p>", inline_html(para), "</p>\n")
                para = String()
        if in_list and not is_item:
            out += "</ul>\n"
            in_list = False
        if l.byte_length() == 0:
            continue
        if is_head:
            var level = 0
            while level < l.byte_length() and l.as_bytes()[level] == UInt8(ord("#")):
                level += 1
            var text = String(String(l[byte=level:]).lstrip())
            level = min(level, 4)
            out += String("<h", level, ">", inline_html(text), "</h", level, ">\n")
        elif is_item:
            if not in_list:
                out += "<ul>\n"
                in_list = True
            out += String("<li>", inline_html(String(l[byte=2:])), "</li>\n")
        else:
            if para.byte_length() > 0:
                para += " "
            para += l
    if para.byte_length() > 0:
        out += String("<p>", inline_html(para), "</p>\n")
    if in_list:
        out += "</ul>\n"
    return out^
