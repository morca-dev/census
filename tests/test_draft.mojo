"""Drafting an issue (`draft`): the facts as the model's input, its reply
read and checked against the facts, and the Markdown.

    pixi run test test_draft
"""

from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true

from draft import (
    MAX_BULLETS,
    MOJO_BULLETS,
    bundle,
    parse_draft,
    parse_reply,
    render,
    request_body,
)
from jscan import Range, each, field, text
from weekdigest import MAX, MOJO, Fact

comptime MONDAY = 1795996800
"""2026-11-30 00:00 UTC, the Monday of 2026-W49."""


def _facts() -> List[Fact]:
    return [
        Fact("tag:mojo/v1.2.0", "tag", MOJO, "", 1, "t", "mojo/v1.2.0", "", "", 0, False,
             "https://github.com/modular/modular/releases/tag/mojo/v1.2.0"),
        Fact("n:1.3.0.dev1", "nightly", MOJO, "", 1, "a", "1.3.0.dev1", "MAX 26.8.0.dev1", "", 0, False, "u"),
        Fact("n:1.3.0.dev2", "nightly", MOJO, "", 2, "b", "1.3.0.dev2", "MAX 26.8.0.dev2", "", 0, False, "u"),
        Fact("mojo-cl:1", "changelog", MOJO, "Library changes", 0, "feedface00",
             "`Dict` has a new `keep_if()` method.", "- `Dict` has a new \"keep_if()\" method.", "added",
             0, False, "https://mojolang.org/releases/nightly/"),
        Fact("mojo-cl:2", "changelog", MOJO, "Fixed", 0, "feedface00", "Fixed a crash.",
             "- Fixed a crash.\n  in `run`.\n[was]\n  in `build`.",
             "changed", 0, False, "https://mojolang.org/releases/nightly/"),
        Fact("c:1111111111", "commit", MOJO, "stdlib", 3, "1111111111aaaa", "[stdlib] Add Dict.keep_if",
             "Mojo/stdlib/std/collections (2)", "", 2, True,
             "https://github.com/modular/modular/commit/1111111111aaaa"),
        Fact("c:2222222222", "commit", MOJO, "language", 4, "2222222222bbbb", "[Mojo] Parser cleanup", "", "", 1,
             False, "https://github.com/modular/modular/commit/2222222222bbbb"),
        Fact("c:3333333333", "commit", MAX, "kernels", 5, "3333333333cccc", "[Kernels] Faster conv", "", "", 4,
             False, "https://github.com/modular/modular/commit/3333333333cccc"),
    ]


def test_bundle_is_json_with_every_fact() raises:
    var s = bundle("2026-W49", MONDAY, _facts())
    var b = s.as_bytes()
    var all = Range(0, len(b))
    assert_equal(text(b, field(b, all, "week")), "2026-W49")
    assert_equal(text(b, field(b, all, "from")), "2026-11-30")
    assert_equal(text(b, field(b, all, "to")), "2026-12-06")
    assert_equal(len(each(b, field(b, all, "nightlies"))), 2)
    assert_equal(text(b, each(b, field(b, all, "releases"))[0]), "mojo/v1.2.0")
    var mojo = field(b, all, "mojo")
    var notes = each(b, field(b, mojo, "changelog"))
    assert_equal(len(notes), 2)
    assert_equal(text(b, field(b, notes[0], "id")), "mojo-cl:1")
    assert_equal(text(b, field(b, notes[0], "section")), "Library changes")
    # Quotes in an entry survive the JSON.
    assert_equal(text(b, field(b, notes[0], "text")), "- `Dict` has a new \"keep_if()\" method.")
    assert_false(field(b, notes[0], "lost").found())
    # A changed entry: its first line, and what it gained and lost, apart.
    assert_equal(text(b, field(b, notes[1], "change")), "changed")
    assert_false(field(b, notes[1], "text").found())
    assert_equal(text(b, field(b, notes[1], "first_line")), "- Fixed a crash.")
    assert_equal(text(b, field(b, notes[1], "gained")), "  in `run`.")
    assert_equal(text(b, field(b, notes[1], "lost")), "  in `build`.")
    var commits = field(b, mojo, "commits")
    var stdlib = each(b, field(b, commits, "stdlib"))
    assert_equal(len(stdlib), 1)
    assert_equal(text(b, field(b, stdlib[0], "id")), "c:1111111111")
    assert_true(field(b, stdlib[0], "notes").found())
    assert_false(field(b, each(b, field(b, commits, "language"))[0], "notes").found())
    var max = field(b, all, "max")
    assert_equal(len(each(b, field(b, max, "changelog"))), 0)
    assert_equal(len(each(b, field(b, field(b, max, "commits"), "kernels"))), 1)


def test_request_body() raises:
    var s = request_body("{\"week\":\"2026-W49\"}")
    var b = s.as_bytes()
    var all = Range(0, len(b))
    assert_equal(text(b, field(b, all, "model")), "claude-sonnet-5-5")
    assert_equal(text(b, field(b, all, "fallbacks")), "default")
    var format = field(b, field(b, all, "output_config"), "format")
    assert_equal(text(b, field(b, format, "type")), "json_schema")
    var props = field(b, field(b, format, "schema"), "properties")
    assert_true(field(b, props, "intro").found())
    assert_true(field(b, props, "mojo").found())
    assert_true(field(b, props, "max").found())
    var m = each(b, field(b, all, "messages"))
    assert_equal(len(m), 1)
    assert_equal(text(b, field(b, m[0], "content")), "{\"week\":\"2026-W49\"}")
    # No thinking or sampling settings: Sonnet 5.5 refuses most of them.
    assert_false(field(b, all, "thinking").found())
    assert_false(field(b, all, "temperature").found())


def test_parse_reply() raises:
    var ok = parse_reply(200, String(
        '{"content":[{"type":"thinking","thinking":""},',
        '{"type":"text","text":"{\\"intro\\":\\"x\\"}"}],',
        '"stop_reason":"end_turn","usage":{"input_tokens":41234,"output_tokens":987}}',
    ))
    assert_equal(ok.error, "")
    assert_equal(ok.text, "{\"intro\":\"x\"}")
    assert_equal(ok.input_tokens, 41234)
    assert_equal(ok.output_tokens, 987)
    var cut = parse_reply(200, '{"content":[{"type":"text","text":"{"}],"stop_reason":"max_tokens","usage":{"input_tokens":5,"output_tokens":7}}')
    assert_equal(cut.error, "stop_reason max_tokens")
    assert_equal(cut.output_tokens, 7)
    assert_equal(parse_reply(200, '{"content":[],"stop_reason":"refusal"}').error, "stop_reason refusal")
    var bad = parse_reply(401, '{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}')
    assert_equal(bad.error, "HTTP 401: invalid x-api-key")


comptime ANSWER = (
    '{"intro":" A week of stdlib work. ","mojo":['
    '{"text":"`Dict` gained `keep_if()`.","facts":["mojo-cl:1","c:1111111111","mojo-cl:2","c:9999999999"]},'
    '{"text":"Made up.","facts":["c:9999999999"]},'
    '{"text":"No facts.","facts":[]},'
    '{"text":"  ","facts":["mojo-cl:2"]}],'
    '"max":[{"text":"Convolutions are faster.","facts":["c:3333333333","c:3333333333"]}]}'
)


def test_parse_draft_keeps_only_cited_facts() raises:
    var d = parse_draft(ANSWER, _facts())
    assert_equal(d.intro, "A week of stdlib work.")
    assert_equal(len(d.mojo), 1)
    # The unknown id is gone; the others keep their order.
    assert_equal(len(d.mojo[0].facts), 3)
    assert_equal(d.mojo[0].facts[2], "mojo-cl:2")
    assert_equal(len(d.max), 1)
    assert_equal(len(d.max[0].facts), 1)
    # An unknown fact, no fact and no text.
    assert_equal(d.dropped, 3)
    assert_equal(d.bullets(), 2)
    with assert_raises():
        _ = parse_draft('["not", "an object"]', _facts())
    with assert_raises():
        _ = parse_draft('{"intro":"x","mojo":[]}', _facts())


def test_parse_draft_limits() raises:
    var s = String('{"intro":"x","mojo":[')
    for i in range(MOJO_BULLETS + 2):
        s += String("," if i > 0 else "", '{"text":"b', i, '","facts":["mojo-cl:1"]}')
    s += '],"max":['
    for i in range(MAX_BULLETS + 1):
        s += String("," if i > 0 else "", '{"text":"m', i, '","facts":["c:3333333333"]}')
    s += "]}"
    var d = parse_draft(s, _facts())
    assert_equal(len(d.mojo), MOJO_BULLETS)
    assert_equal(len(d.max), MAX_BULLETS)
    assert_equal(d.dropped, 3)


def test_render() raises:
    var facts = _facts()
    var md = render("2026-W49", MONDAY, "2026-W49-1765000000", parse_draft(ANSWER, facts), facts)
    var want = String(
        "# This Week in Mojo: 2026-W49\n\n",
        "*Nov 30 to Dec 6, 2026. Draft 2026-W49-1765000000, written by claude-sonnet-5-5",
        " from 8 facts and not yet edited or published.*\n\n",
        "A week of stdlib work.\n\n",
        "## Mojo\n\n",
        # One `changelog` link for two entries of the same page.
        "- `Dict` gained `keep_if()`. ([changelog](https://mojolang.org/releases/nightly/),",
        " [`1111111`](https://github.com/modular/modular/commit/1111111111aaaa))\n\n",
        "## MAX\n\n",
        "- Convolutions are faster. ([`3333333`](https://github.com/modular/modular/commit/3333333333cccc))\n\n",
        "## Nightlies and releases\n\n",
        "2 nightlies shipped, from `1.3.0.dev1` to `1.3.0.dev2`.\n\n",
        "Released: [mojo/v1.2.0](https://github.com/modular/modular/releases/tag/mojo/v1.2.0).\n",
    )
    assert_equal(md, want)
    # A quiet week, across a year's end.
    var quiet = render("2026-W53", 1798416000, "id", parse_draft('{"intro":"Quiet.","mojo":[],"max":[]}', facts), List[Fact]())
    assert_true("*Dec 28, 2026 to Jan 3, 2027. " in quiet)
    assert_true("## Mojo\n\nNothing to report this week.\n\n" in quiet)
    assert_true("No nightly shipped this week.\n" in quiet)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
