"""A repository's README: its start from GitHub (`readme`), and the sentence
in it that says what the project is (`readme_summary`), for a repository
whose owner gave it no description on GitHub."""

from fetch import raw_file

comptime README_BYTES = 8000
comptime SUMMARY_MIN = 20
"""Bytes of words a paragraph needs to be taken as the summary: less is a
name, a language switch or a lone link."""


def readme(repo: String) raises -> String:
    """The start of the repository's README from its default branch, at
    most `README_BYTES` (cut at a line), or "" without one."""
    var body = String()
    for name in ["README.md", "readme.md", "Readme.md", "README.markdown", "README"]:
        body = raw_file(repo, "HEAD", name)
        if body:
            break
    if body.byte_length() <= README_BYTES:
        return body^
    var b = body.as_bytes()
    var cut = README_BYTES
    while cut > 0 and b[cut] != 0x0A:
        cut -= 1
    if cut == 0:
        cut = README_BYTES
        while cut > 0 and (b[cut] & 0xC0) == 0x80:
            cut -= 1
    return String(StringSpan(unsafe_from_utf8=Span(b)[0:cut]), "\n[…]")


def _closing(b: Span[UInt8, _], at: Int, open: UInt8, close: UInt8) -> Int:
    """The index of the bracket that closes the one at `at`, or -1."""
    var depth = 0
    for i in range(at, len(b)):
        if b[i] == open:
            depth += 1
        elif b[i] == close:
            depth -= 1
            if depth == 0:
                return i
    return -1


def _is_letter(c: UInt8) -> Bool:
    """An ASCII letter, or the first byte of another alphabet's character:
    not of the signs, dashes, bullets and emoji that UTF-8 starts with C2,
    E2, EF and F0."""
    return (
        (c >= 0x41 and c <= 0x5A) or (c >= 0x61 and c <= 0x7A)
        or (c >= 0xC3 and c <= 0xEE and c != 0xE2)
    )


def plain(s: String) -> Tuple[String, Bool]:
    """A line of Markdown as plain text: links as their words, without
    images, HTML tags and the marks of bold and code. And whether it has
    words outside its links, which a row of badges or a menu hasn't."""
    var b = s.as_bytes()
    var out = List[UInt8]()
    var words = False
    var code = False
    var i = 0
    while i < len(b):
        var c = b[i]
        if c == UInt8(ord("`")):
            code = not code
            i += 1
            continue
        if not code:
            var image = c == UInt8(ord("!")) and i + 1 < len(b) and b[i + 1] == UInt8(ord("["))
            if image or c == UInt8(ord("[")):
                var start = i + 1 if image else i
                var end = _closing(b, start, UInt8(ord("[")), UInt8(ord("]")))
                var after = -1
                if end > 0 and end + 1 < len(b):
                    if b[end + 1] == UInt8(ord("(")):
                        after = _closing(b, end + 1, UInt8(ord("(")), UInt8(ord(")")))
                    elif b[end + 1] == UInt8(ord("[")):
                        after = _closing(b, end + 1, UInt8(ord("[")), UInt8(ord("]")))
                if after > 0:
                    if not image:
                        var label = plain(String(StringSpan(unsafe_from_utf8=b[start + 1 : end])))
                        out.extend(label[0].as_bytes())
                    i = after + 1
                    continue
            if c == UInt8(ord("<")) and i + 1 < len(b) and (_is_letter(b[i + 1]) or b[i + 1] == UInt8(ord("/"))):
                var end = _closing(b, i, UInt8(ord("<")), UInt8(ord(">")))
                if end > 0:
                    i = end + 1
                    continue
            if c == UInt8(ord("*")):
                i += 1
                continue
            if c == UInt8(ord("_")) and i + 1 < len(b) and b[i + 1] == UInt8(ord("_")):
                i += 2
                continue
        if _is_letter(c):
            words = True
        out.append(c)
        i += 1
    return (String(StringSpan(unsafe_from_utf8=Span(out))), words)


def _rule(line: String) -> Bool:
    """Only `=` or `-`: a heading's underline, a rule, or front matter's
    fence."""
    for c in line.as_bytes():
        if c != UInt8(ord("=")) and c != UInt8(ord("-")):
            return False
    return line.byte_length() >= 2


def _list_item(line: String) -> Bool:
    if line.startswith("- ") or line.startswith("* ") or line.startswith("+ "):
        return True
    var b = line.as_bytes()
    var i = 0
    while i < len(b) and b[i] >= 0x30 and b[i] <= 0x39:
        i += 1
    return i > 0 and i + 1 < len(b) and (b[i] == UInt8(ord(".")) or b[i] == UInt8(ord(")"))) and b[i + 1] == 0x20


def first_sentence(s: String) -> String:
    """`s` up to the first `.`, `!` or `?` that a space and no lowercase
    letter follow, so `e.g. this` and `1.2.0` don't end it."""
    var b = s.as_bytes()
    for i in range(len(b) - 2):
        if b[i] != UInt8(ord(".")) and b[i] != UInt8(ord("!")) and b[i] != UInt8(ord("?")):
            continue
        if b[i + 1] != 0x20 or (b[i + 2] >= 0x61 and b[i + 2] <= 0x7A):
            continue
        var head = String(s[byte = 0 : i + 1])
        if head.endswith("e.g.") or head.endswith("i.e.") or head.endswith(" vs."):
            continue
        return head^
    return s.copy()


def readme_summary(body: String) -> String:
    """The first sentence of a README's first paragraph of prose, as plain
    text, or "" when it has none. Headings, badges, menus, lists, tables,
    quotes, code, HTML blocks and front matter are passed over. It is the
    author's own sentence, in their language."""
    var lines = List[String]()
    for l in body.split("\n"):
        lines.append(String(String(l).strip()))
    var i = 0
    if len(lines) > 0 and lines[0] == "---":
        for k in range(1, len(lines)):
            if lines[k] == "---":
                i = k + 1
                break
    var para = String()
    var fence = String()
    while i <= len(lines):
        # One blank line more than there are, to end the last paragraph.
        var line = lines[i].copy() if i < len(lines) else String()
        i += 1
        if fence:
            if line.startswith(fence):
                fence = String()
            continue
        if line.startswith("<!--"):
            while "-->" not in line and i < len(lines):
                line = lines[i].copy()
                i += 1
            continue
        if para and _rule(line):
            para = String()  # it was a heading
            continue
        var code = line.startswith("```") or line.startswith("~~~")
        var ends = (
            code or line.byte_length() == 0 or line.startswith("#") or line.startswith("<")
            or line.startswith("|") or line.startswith(">") or _list_item(line) or _rule(line)
            or line == "[…]"
        )
        if ends:
            if para.byte_length() >= SUMMARY_MIN:
                return first_sentence(para)
            para = String()
            if code:
                fence = String(line[byte=0:3])
            continue
        var p = plain(line)
        if not p[1]:
            continue
        if para:
            para += " "
        para += String(p[0].strip())
    return String()
