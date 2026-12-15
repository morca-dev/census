"""The Spotlight section (`spotlight`): ranking, the model's material, and
reading and cleaning its answer."""

from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true

from issue import issue_markdown, markdown_html
from spotlight import (
    Candidate,
    clean_text,
    material,
    owner_left_out,
    parse_text,
    rank,
    request_body,
    spotlight_markdown,
    words,
)


def _c(repo: String, score: Int64, stars: Int64) -> Candidate:
    return Candidate(
        repo, "A library", stars, 0, 5, ["Add parser", "Fix CI"], "MIT", "26.1",
        Int64(1_760_000_000) * 1_000_000, 120, 4000, 2, ["mojo", "json"], score,
    )


def test_rank() raises:
    var cs: List[Candidate] = [_c("a/low", 5, 100), _c("b/tie", 9, 10), _c("c/tie", 9, 50), _c("a/tie", 9, 50)]
    rank(cs)
    assert_equal(cs[0].repo, "a/tie")  # score, then stars, then name
    assert_equal(cs[1].repo, "c/tie")
    assert_equal(cs[2].repo, "b/tie")
    assert_equal(cs[3].repo, "a/low")


def test_owner_left_out() raises:
    assert_true(owner_left_out("modular/modular"))
    assert_true(owner_left_out("Modular/mojo-gpu-puzzles"))
    assert_true(owner_left_out("modularml/mojo"))
    assert_false(owner_left_out("modularity/x"))


def test_material() raises:
    var m = material(_c("acme/json", 9, 42), "# json\n\nParses JSON.")
    assert_true(m.startswith("Project: acme/json (https://github.com/acme/json)\n"))
    assert_true("Stars: 42 (0 gained this week)\n" in m)
    assert_true("First commit with Mojo: 2025-10-09\n" in m)
    assert_true("Commits: 120 in all, 5 this week\n" in m)
    assert_true("Census repositories that depend on it: 2\n" in m)
    assert_true("GitHub topics: mojo, json\n" in m)
    assert_true("- Add parser\n- Fix CI\n" in m)
    assert_true(m.endswith("README (start):\n\n# json\n\nParses JSON."))
    assert_true(material(_c("acme/json", 9, 42), "").endswith("(none)"))
    # The request carries the material as the user message.
    assert_true('"name":"spotlight"' in request_body("hello"))


def test_clean_text() raises:
    assert_equal(
        clean_text("## acme/json\nFirst  line\ncontinues.\n\n\n- Second para.\n"),
        "acme/json First  line continues.\n\nSecond para.",
    )
    assert_equal(words("one two\n\nthree"), 3)


def test_parse_text() raises:
    var long = String("word ") * 60
    assert_equal(words(parse_text(String('{"text":"', long, '"}'))), 60)
    with assert_raises():
        _ = parse_text('{"text":"too short"}')
    with assert_raises():
        _ = parse_text('{"other":"x"}')
    with assert_raises():
        _ = parse_text(String('{"text":"', String("w ") * 300, '"}'))


def test_section() raises:
    var md = spotlight_markdown("acme/json", 42, "Para one.\n\nPara two.")
    assert_equal(
        md,
        "## Spotlight: acme/json\n\nPara one.\n\nPara two.\n\n"
        "[acme/json on GitHub](https://github.com/acme/json) · "
        "[on Mojourney](https://mojourney.dev/repos/acme/json) · 42 stars\n",
    )
    var body = issue_markdown("intro\n\n## Mojo\n", "## Around\n", md)
    assert_true(body.startswith("intro\n\n## Mojo\n\n## Spotlight: acme/json\n"))
    assert_true(body.endswith("42 stars\n\n## Around\n"))
    var html = markdown_html(body)
    assert_true("<h2>Spotlight: acme/json</h2>" in html)
    assert_true("<p>Para one.</p>\n<p>Para two.</p>" in html)
    assert_true('<a href="https://github.com/acme/json">acme/json on GitHub</a>' in html)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
