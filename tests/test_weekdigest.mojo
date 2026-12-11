"""A week of modular/modular as facts (`weekdigest`): commits by product
and area, what a changelog gained, and nightlies.

    pixi run test test_weekdigest
"""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from weekdigest import (
    MAX,
    MOJO,
    WeekCommit,
    area_of,
    area_rules,
    changelog_diff,
    changelog_entries,
    classify,
    nightly_of,
    parse_week_log,
    tag_product,
)


def test_area_of() raises:
    var rules = area_rules()
    var a = area_of(rules, "Mojo/stdlib/std/collections/dict.mojo")
    assert_equal(a[0], MOJO)
    assert_equal(a[1], "stdlib")
    # An exception comes before its directory.
    assert_equal(area_of(rules, "Mojo/stdlib/std/_gpu/host.mojo")[1], "gpu")
    assert_equal(area_of(rules, "Mojo/tools/mojo-lsp-server/main.cpp")[1], "tooling")
    assert_equal(area_of(rules, "Mojo/tools/kgen-opt/main.cpp")[1], "language")
    assert_equal(area_of(rules, "Mojo/lib/MojoParser/Parser.cpp")[1], "language")
    assert_equal(area_of(rules, "Mojo/docs/site/nightly-changelog.md")[1], "docs")
    assert_equal(area_of(rules, "Mojo/pixi.lock")[1], "other")
    var k = area_of(rules, "max/kernels/src/nn/conv.mojo")
    assert_equal(k[0], MAX)
    assert_equal(k[1], "kernels")
    assert_equal(area_of(rules, "max/python/max/pipelines/x.py")[1], "models")
    assert_equal(area_of(rules, "max/python/max/graph/x.py")[1], "python")
    assert_equal(area_of(rules, "max/tests/integration/x.py")[1], "other")
    # Outside both products.
    assert_equal(area_of(rules, "GraphCompiler/lib/x.cpp")[0], "")
    assert_equal(area_of(rules, "bazel/x.bzl")[0], "")


def test_parse_week_log() raises:
    var log = String(
        "@@aaaaaaaaaaaaaaaa 1764833000 [stdlib] Add `Dict.keep_if`\n",
        "\n",
        "Mojo/stdlib/std/collections/dict.mojo\n",
        "Mojo/stdlib/test/collections/test_dict.mojo\n",
        "@@bbbbbbbbbbbbbbbb 1764832000 Subject with  two spaces\n",
        "@@cccc notatime x\n",
        "stray/path\n",
    )
    var cs = parse_week_log(log)
    assert_equal(len(cs), 2)
    assert_equal(cs[0].sha, "aaaaaaaaaaaaaaaa")
    assert_equal(cs[0].at, 1764833000 * 1_000_000)
    assert_equal(cs[0].subject, "[stdlib] Add `Dict.keep_if`")
    assert_equal(len(cs[0].paths), 2)
    assert_equal(cs[1].subject, "Subject with  two spaces")
    # The path after a header that didn't parse goes to the commit before.
    assert_equal(len(cs[1].paths), 1)


def _commit(subject: String, paths: List[String]) -> WeekCommit:
    return WeekCommit(String("0123456789abcdef0123"), 1764833000 * 1_000_000, subject, paths.copy())


def test_classify() raises:
    var rules = area_rules()
    # Most files decide the product, then the area.
    var f = classify(rules, _commit("[stdlib] Add io_uring wait arguments", [
        "Mojo/stdlib/std/io/uring.mojo", "Mojo/stdlib/test/io/test_uring.mojo",
        "Mojo/docs/site/nightly-changelog.md", "max/kernels/src/nn/x.mojo",
    ]))
    assert_true(Bool(f))
    assert_equal(f.value().id, "c:0123456789")
    assert_equal(f.value().kind, "commit")
    assert_equal(f.value().product, MOJO)
    assert_equal(f.value().area, "stdlib")
    assert_equal(f.value().files, 3)
    assert_true(f.value().notes)
    assert_equal(f.value().body, "Mojo/stdlib/std/io (1), Mojo/stdlib/test/io (1), Mojo/docs/site (1)")
    assert_equal(f.value().url, "https://github.com/modular/modular/commit/0123456789abcdef0123")
    var m = classify(rules, _commit("[MAX] Serve a model", [
        "max/python/max/pipelines/a.py", "max/python/max/pipelines/b.py", "Mojo/stdlib/std/x.mojo",
    ]))
    assert_equal(m.value().product, MAX)
    assert_equal(m.value().area, "models")
    assert_false(m.value().notes)
    # A tie between products goes to Mojo.
    var tie = classify(rules, _commit("both", ["max/kernels/a.mojo", "Mojo/lib/a.cpp"]))
    assert_equal(tie.value().product, MOJO)
    assert_equal(tie.value().area, "language")
    # Neither product, and the sync's bookkeeping: not facts.
    assert_false(Bool(classify(rules, _commit("[bazel] Bump", ["bazel/x.bzl", "MODULE.bazel"]))))
    assert_false(Bool(classify(rules, _commit("Mark external PRs as merged", ["Mojo/x"]))))


def test_nightly() raises:
    var s = String("[Release] Pin lockfiles to Mojo 1.3.0.dev2026120405, MAX 26.8.0.dev2026120405")
    var v = nightly_of(s)
    assert_equal(v[0], "1.3.0.dev2026120405")
    assert_equal(v[1], "26.8.0.dev2026120405")
    assert_equal(nightly_of("[Release] Something else")[0], "")
    var f = classify(area_rules(), _commit(s, ["Mojo/pixi.lock", "max/pixi.lock"]))
    assert_equal(f.value().kind, "nightly")
    assert_equal(f.value().id, "n:1.3.0.dev2026120405")
    assert_equal(f.value().title, "1.3.0.dev2026120405")
    assert_equal(f.value().body, "MAX 26.8.0.dev2026120405")


comptime OLD = """---
title: Mojo nightly
---

This version is still a work in progress.

## Language enhancements

- `guard` is now stable.

- Experimental typed `except` clauses:

  ```mojo
  # not a heading
  except IOError __as error:
  ```

## Library changes

- These types use `snake_case` members:

  - `Mode`: `benchmark`.

### Interior origins

- Removed soon.
"""

comptime NEW = """---
title: Mojo nightly
---

This version is still a work in progress.

## Language enhancements

- `guard` is now stable.

- `try` blocks now support typed `except` clauses:

  ```mojo
  # not a heading
  except IOError as error:
  ```

## Library changes

- `Dict` has a new `keep_if()` method.

- These types use `snake_case` members:

  - `Mode`: `benchmark`.
  - `Bool`: `max` and `min`.

A paragraph that belongs to no bullet.

### Interior origins

- Removed soon.
"""


def test_changelog_entries() raises:
    var es = changelog_entries(OLD)
    assert_equal(len(es), 4)
    assert_equal(es[0].section, "Language enhancements")
    assert_equal(es[0].text(), "- `guard` is now stable.")
    # The code block's `#` line is the bullet's, and the blank line before
    # the next heading isn't.
    assert_equal(len(es[1].lines), 6)
    assert_equal(es[3].section, "Library changes / Interior origins")
    assert_equal(len(changelog_entries(NEW)), 5)


def test_changelog_diff() raises:
    var fs = changelog_diff(MOJO, "feedface", OLD, NEW)
    assert_equal(len(fs), 3)
    # Reworded: it keeps half the old entry's words, so it is a change, told
    # as the runs of words it gained and lost.
    assert_equal(fs[0].id, "mojo-cl:1")
    assert_equal(fs[0].kind, "changelog")
    assert_equal(fs[0].change, "changed")
    assert_equal(fs[0].area, "Language enhancements")
    assert_equal(fs[0].title, "`try` blocks now support typed `except` clauses:")
    assert_equal(
        fs[0].body,
        "- `try` blocks now support typed `except` clauses:\n"
        "- `try` blocks now support typed `except` clauses: ```mojo …\n"
        "… a heading except IOError as error: ```\n[was]\n"
        "- Experimental typed `except` clauses: ```mojo …\n"
        "… a heading except IOError __as error: ```",
    )
    assert_equal(fs[0].sha, "feedface")
    assert_equal(fs[0].url, "https://mojolang.org/releases/nightly/")
    # New.
    assert_equal(fs[1].change, "added")
    assert_equal(fs[1].body, "- `Dict` has a new `keep_if()` method.")
    # Grew: its first line, then only the words it gained.
    assert_equal(fs[2].change, "changed")
    assert_equal(
        fs[2].body,
        "- These types use `snake_case` members:\n"
        "… members: - `Mode`: `benchmark`. - `Bool`: `max` and `min`.",
    )
    # Lines wrapped differently, same words: not a fact.
    var wrapped = changelog_diff(
        MOJO, "s", "## A\n\n- One two\n  three four.\n", "## A\n\n- One two three\n  four.\n"
    )
    assert_equal(len(wrapped), 0)
    # Rewrapped with one module renamed: only that change, not the paragraph.
    var renamed = changelog_diff(
        MAX, "s",
        "## K\n\n- The legacy types are removed. Use the typed layouts in\n  `layout.tile_layout` for layout values.\n",
        "## K\n\n- The legacy types are removed. Use the typed\n  layouts in `layout.layout` for layout values.\n",
    )
    assert_equal(len(renamed), 1)
    assert_equal(renamed[0].change, "changed")
    assert_equal(
        renamed[0].body,
        "- The legacy types are removed. Use the typed\n"
        "… the typed layouts in `layout.layout` for layout values.\n[was]\n"
        "… the typed layouts in `layout.tile_layout` for layout values.",
    )
    # Grown to more than twice its size, it is still the same entry.
    var grown = changelog_diff(
        MOJO, "s",
        "## L\n\n- Members are `snake_case`:\n  - `A`: `x`.\n",
        "## L\n\n- Members are `snake_case`:\n  - `A`: `x`.\n  - `B`: `y`.\n  - `C`: `z`.\n  - `D`: `w`.\n",
    )
    assert_equal(len(grown), 1)
    assert_equal(grown[0].change, "changed")
    # Nothing new, and a file that didn't exist before.
    assert_equal(len(changelog_diff(MOJO, "s", NEW, NEW)), 0)
    var first = changelog_diff(MAX, "s", "", OLD)
    assert_equal(len(first), 4)
    assert_equal(first[0].id, "max-cl:1")
    assert_equal(first[0].url, "https://max.modular.com/nightly-changelog/")
    # A reset changelog (entries moved to a release's page) has no facts.
    assert_equal(len(changelog_diff(MOJO, "s", NEW, "## Language enhancements\n")), 0)


def test_tag_product() raises:
    assert_equal(tag_product("max/v26.7.0"), MAX)
    assert_equal(tag_product("mojo/v1.2.0"), MOJO)
    assert_equal(tag_product("modular/v26.2.0"), MOJO)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
