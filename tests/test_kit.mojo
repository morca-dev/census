"""The Kit draft broadcast weekly_digest makes (`kit`): its JSON, and
reading Kit's replies."""

from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true

from jscan import Range, field, text
from kit import (
    broadcast_body,
    broadcast_id,
    content_html,
    find_subject,
    kit_error,
    parse_broadcast,
    preview,
    update_body,
)


def test_preview() raises:
    assert_equal(preview("  Short intro.  "), "Short intro.")
    var long = String("Mojo 26.1 ships ") + String("word ") * 40
    var p = preview(long, 40)
    assert_true(p.endswith("…"))
    assert_true(p.byte_length() <= 40 + "…".byte_length())
    assert_false(p.startswith(" "))
    # Cut at a space, never inside a word.
    assert_equal(p, "Mojo 26.1 ships word word word word word…")
    # A multi-byte character at the cut isn't split.
    var e = preview(String("é") * 30, 9)
    assert_equal(e, String("é") * 4 + "…")


def test_body() raises:
    var html = String('<h2>Mojo</h2>\n<p>A "quoted" line</p>')
    var body = broadcast_body(
        "2026-W50", "2026-W50-1797", "This Week in Mojo: Dec 7 to 13, 2026",
        "The week in Mojo.", html,
    )
    var b = body.as_bytes()
    var all = Range(0, len(b))
    assert_equal(text(b, field(b, all, "subject")), "This Week in Mojo: Dec 7 to 13, 2026")
    assert_equal(text(b, field(b, all, "preview_text")), "The week in Mojo.")
    assert_equal(
        text(b, field(b, all, "description")),
        "This Week in Mojo 2026-W50, issue 2026-W50-1797",
    )
    assert_equal(text(b, field(b, all, "content")), content_html("2026-W50", html))
    assert_true(content_html("2026-W50", html).startswith(
        '<p><em><a href="https://mojourney.dev/weekly/2026-W50">'
    ))
    assert_true(content_html("2026-W50", html).endswith(html))
    # A draft, not on Kit's web feed, to everyone.
    assert_true('"public":false' in body)
    assert_true('"send_at":null' in body)
    assert_false("subscriber_filter" in body)


def test_broadcast_id() raises:
    assert_equal(broadcast_id('{"broadcast":{"id":7,"status":"draft","subject":"x"}}'), 7)
    with assert_raises():
        _ = broadcast_id('{"errors":["nope"]}')


def _there(content: String, more: String = '"status":"draft","send_at":null,"public":false') -> String:
    return String(
        '{"broadcast":{"id":7,"subject":"Mine","preview_text":"Old line.","email_address":"a@b.test",',
        more, ',"content":"', content, '"}}',
    )


def test_update() raises:
    var d = parse_broadcast(_there("<p>old</p>"))
    # Still what was put in it, or already the new content: may be updated.
    assert_equal(d.kept("<p>old</p>\n", "<p>new</p>"), "")
    assert_equal(d.kept("<p>older</p>", "<p>old</p>"), "")
    # Anything else is the editor's.
    assert_equal(d.kept("<p>was</p>", "<p>new</p>"), "kept: edited in Kit")
    for more in [
        '"status":"completed","send_at":null,"public":false',
        '"status":"draft","send_at":"2026-12-28T15:00:00Z","public":false',
        '"status":"draft","send_at":null,"public":true',
    ]:
        assert_equal(
            parse_broadcast(_there("<p>old</p>", more)).kept("<p>old</p>", "<p>new</p>"), "kept: scheduled or sent"
        )
    var body = update_body(d, "2026-W52", "2026-W52-9", "Old line.", "New line.", "<p>new</p>")
    var b = body.as_bytes()
    var all = Range(0, len(b))
    assert_equal(text(b, field(b, all, "subject")), "Mine")
    assert_equal(text(b, field(b, all, "preview_text")), "New line.")
    assert_equal(text(b, field(b, all, "email_address")), "a@b.test")
    assert_equal(text(b, field(b, all, "content")), content_html("2026-W52", "<p>new</p>"))
    assert_true('"public":false,"send_at":null' in body)
    assert_false("subscriber_filter" in body or "email_template_id" in body)
    # A preview text written in Kit stays.
    body = update_body(d, "2026-W52", "2026-W52-9", "Another.", "New line.", "x")
    assert_true('"preview_text":"Old line."' in body)
    with assert_raises():
        _ = parse_broadcast('{"errors":["nope"]}')


def test_find_subject() raises:
    var page1 = (
        '{"broadcasts":[{"id":3,"subject":"This Week in Mojo: Nov 30 to Dec 6, 2026",'
        '"status":"completed"},{"id":4,"subject":"Hello","status":"draft"}],'
        '"pagination":{"has_previous_page":false,"has_next_page":true,'
        '"start_cursor":"WzNd","end_cursor":"WzRd","per_page":2}}'
    )
    var p = find_subject(page1, "This Week in Mojo: Dec 7 to 13, 2026")
    assert_equal(p.found, 0)
    assert_equal(p.next, "WzRd")
    p = find_subject(page1, "This Week in Mojo: Nov 30 to Dec 6, 2026")
    assert_equal(p.found, 3)
    assert_equal(p.status, "completed")
    var last = (
        '{"broadcasts":[],"pagination":{"has_previous_page":true,'
        '"has_next_page":false,"start_cursor":null,"end_cursor":null,"per_page":2}}'
    )
    p = find_subject(last, "anything")
    assert_equal(p.found, 0)
    assert_equal(p.next, "")


def test_kit_error() raises:
    assert_equal(
        kit_error(422, '{"errors":["Subject is required","Content is required"]}'),
        "Kit answered HTTP 422: Subject is required; Content is required",
    )
    assert_equal(kit_error(502, "Bad Gateway"), "Kit answered HTTP 502: Bad Gateway")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
