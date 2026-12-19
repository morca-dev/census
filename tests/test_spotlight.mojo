"""The Spotlight section (`spotlight`): ranking, the model's material, and
reading and cleaning its answer."""

from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true

from std.os import getenv, setenv
from std.subprocess import run

from issue import issue_markdown, markdown_html
from model import Library
from spotlight_queue import Queued, decode, encode, entry_path, load, load_all, queue_root, remove, save, sort_queue, valid_repo
from spotlight import (
    Candidate,
    WeekData,
    age_words,
    pick_queued,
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
    var lib = _lib("acme/json")  # created 2023-11-14
    lib.stars = 42
    var at = Int64(1_766_000_000) * 1_000_000  # 2025-12-17
    var md = spotlight_markdown(lib, at, "Para one.\n\nPara two.")
    assert_equal(
        md,
        "## Spotlight: acme/json\n\nPara one.\n\nPara two.\n\n"
        "[acme/json on GitHub](https://github.com/acme/json) · "
        "[on Mojourney](https://mojourney.dev/repos/acme/json) · 42 stars · 3 forks · 2 years old · MIT\n",
    )
    var body = issue_markdown("intro\n\n## Mojo\n", "## Around\n", md)
    assert_true(body.startswith("intro\n\n## Mojo\n\n## Spotlight: acme/json\n"))
    assert_true(body.endswith("2 years old · MIT\n\n## Around\n"))
    var html = markdown_html(body)
    assert_true("<h2>Spotlight: acme/json</h2>" in html)
    assert_true("<p>Para one.</p>\n<p>Para two.</p>" in html)
    assert_true('<a href="https://github.com/acme/json">acme/json on GitHub</a>' in html)
    # What the census doesn't have is left out, and one is singular.
    lib.stars = 1
    lib.forks = 1
    lib.created_at = 0
    lib.license = ""
    assert_true(spotlight_markdown(lib, at, "Text.").endswith(") · 1 star · 1 fork\n"))


def test_age_words() raises:
    var feb20 = Int64(1_771_561_128) * 1_000_000  # 2026-02-20
    var day = Int64(86_400) * 1_000_000
    assert_equal(age_words(feb20, feb20 + 5 * day), "less than a month old")
    assert_equal(age_words(feb20, feb20 + 28 * day), "1 month old")  # Mar 20
    assert_equal(age_words(feb20, feb20 + 302 * day), "9 months old")  # Dec 19
    assert_equal(age_words(feb20, feb20 + 303 * day), "10 months old")  # Dec 20
    assert_equal(age_words(feb20, feb20 + 729 * day), "23 months old")
    assert_equal(age_words(feb20, feb20 + 730 * day), "2 years old")


def _lib(repo: String, aliases: List[String] = List[String]()) -> Library:
    return Library(
        repo, "A library", 1_700_000_000_000_000, 1_700_000_000_000_000, "language", 9, 3, "MIT",
        100, 4, 1_700_000_000_000_000, 1_710_000_000_000_000, 2_000, 10, "pixi", "25.1",
        List[String](), 0, 1, 2, False, "ok", "", "pixi.lock", "", "", -1, List[String](),
        List[String](), List[String](), List[String](), List[String](), "rattler", repo,
        aliases.copy(),
    )


def test_queue_root() raises:
    _ = setenv("CONSOLE_EDITOR_DIR", "")
    _ = setenv("MORCA_WAREHOUSE", "s3://bucket/warehouse")
    assert_equal(queue_root(), "s3://bucket/editor")
    _ = setenv("MORCA_WAREHOUSE", "build/lake")
    assert_equal(queue_root(), "build/lake-editor")
    _ = setenv("CONSOLE_EDITOR_DIR", "s3://b/x/")
    assert_equal(queue_root(), "s3://b/x")
    assert_equal(entry_path("s3://b/x", "Acme/JSON"), "s3://b/x/spotlights/acme/json.json")
    for bad in ["acme", "acme/../x", "../acme", "a/b/c", "acme/js on", "acme/..", "/json"]:
        assert_false(valid_repo(String(bad)), String(bad))
    with assert_raises():
        _ = entry_path("r", "acme/..")


def test_queue_store() raises:
    var dir = String(getenv("TMPDIR", "/tmp").rstrip("/"), "/census-test-queue")
    _ = run(String("rm -rf '", dir, "'"))
    assert_equal(len(load_all(dir)), 0)
    var q = Queued("acme/json", "Line \"one\".\n\nTwo.", 3, 1_765_000_000, "marius")
    assert_equal(decode(encode(q)).text, q.text)
    save(dir, q)
    save(dir, Queued("acme/http", "x", 3, 1_764_000_000, "marius"))
    save(dir, Queued("acme/toml", "y", 9, 1_766_000_000, "marius"))
    save(dir, Queued("acme/zero", "z", 0, 1_700_000_000, "marius"))
    var all = load_all(dir)
    assert_equal(len(all), 4)
    # Priority first, then the one saved first.
    assert_equal(all[0].repo, "acme/toml")
    assert_equal(all[1].repo, "acme/http")
    assert_equal(all[2].repo, "acme/json")
    assert_equal(all[3].repo, "acme/zero")
    assert_equal(load(dir, "ACME/Json").value().text, q.text)
    remove(dir, "acme/json")
    assert_false(load(dir, "acme/json"))
    _ = run(String("rm -rf '", dir, "'"))


def test_pick_queued() raises:
    _ = setenv("MORCA_WAREHOUSE", String(getenv("TMPDIR", "/tmp").rstrip("/"), "/census-test-no-lake"))
    var libs: List[Library] = [_lib("acme/json", ["old/json"]), _lib("acme/http"), _lib("acme/toml")]
    var d = WeekData(libs^, 1_765_152_000)
    var queue: List[Queued] = [
        Queued("acme/parked", "text", 0, 1, "m"),
        Queued("ghost/repo", "text", 9, 1, "m"),  # not a library
        Queued("old/json", "text", 8, 1, "m"),  # an old name of acme/json
        Queued("acme/http", "", 7, 1, "m"),  # no text
        Queued("acme/toml", "text", 6, 1, "m"),
    ]
    sort_queue(queue)
    var used = Dict[String, Bool]()
    assert_equal(queue[pick_queued(queue, d, used)].repo, "old/json")
    assert_equal(d.current("OLD/json"), "acme/json")
    # Once acme/json is spotlighted, under either name, the next is taken.
    used["acme/json"] = True
    assert_equal(queue[pick_queued(queue, d, used)].repo, "acme/toml")
    used["acme/toml"] = True
    assert_equal(pick_queued(queue, d, used), -1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
