"""Incidental Mojo (`incidental`): which repositories the rule marks, from
mojo.repos' `found_by` and the lines of Mojo at the last commit, and the
top tables' keys with them left out.

    pixi run test
"""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from incidental import (
    INCIDENTAL_LINES,
    how_of,
    incidental_why,
    is_incidental,
    push_only,
    signals_of,
    without_incidental,
)
from overview import top_gains


def test_how_and_signals() raises:
    assert_equal(how_of("push / push"), "push")
    assert_equal(how_of("name,description / manifest pixi.toml"), "manifest pixi.toml")
    assert_equal(how_of("search / language"), "language")
    assert_equal(how_of("language"), "language")
    var s = signals_of("name,description,push / push")
    assert_equal(len(s), 3)
    assert_equal(s[0], "name")
    assert_equal(s[2], "push")
    assert_equal(len(signals_of("push")), 0)


def test_push_only() raises:
    assert_true(push_only("push / push"))
    # The name or the description says Mojo: a Mojo repo, however small.
    assert_false(push_only("name,push / push"))
    assert_false(push_only("description,push / push"))
    assert_false(push_only("name,description,push / push"))
    # Accepted by GitHub's language or a manifest, even with a push signal.
    assert_false(push_only("push / language"))
    assert_false(push_only("name,push / manifest pixi.toml"))
    assert_false(push_only("search / language"))
    # GitHub's search said language:Mojo: not push-only, whatever settled it.
    assert_false(push_only("search,push / push"))


def test_is_incidental() raises:
    assert_equal(INCIDENTAL_LINES, 50)
    # mouredev/retos-programacion-2023: 2 lines, entered by a push.
    assert_true(is_incidental("push / push", 2, 5990))
    # rd4com/mojo-learning: 0 lines, but its name and description say Mojo.
    assert_false(is_incidental("name,description,push / push", 0, 119))
    assert_false(is_incidental("name,push / push", 2, 2))
    assert_false(is_incidental("description,push / push", 2, 2))
    assert_true(is_incidental("push / push", INCIDENTAL_LINES - 1, 3))
    assert_false(is_incidental("push / push", INCIDENTAL_LINES, 3))
    assert_false(is_incidental("push / push", 4_000, 3))
    # Few lines, but GitHub or a manifest says it is a Mojo project.
    assert_false(is_incidental("name / language", 2, 10))
    assert_false(is_incidental("name / manifest mojoproject.toml", 0, 10))
    # History not read yet: its lines aren't known.
    assert_false(is_incidental("push / push", 0, 0))


def test_why() raises:
    var w = incidental_why(2)
    assert_true("only through a pushed commit" in w, w)
    assert_true("2 lines of Mojo now, under 50" in w, w)
    assert_true("1 line of Mojo" in incidental_why(1))


def test_top_tables_leave_them_out() raises:
    var stars: List[Int64] = [5663, 40, 135, 12]
    var inc: List[Bool] = [True, False, True, False]
    var kept = without_incidental(stars, inc)
    assert_equal(kept[0], 0)
    assert_equal(kept[1], 40)
    var top = top_gains(kept, 10)
    assert_equal(len(top), 2)
    assert_equal(top[0], 1)
    assert_equal(top[1], 3)
    # The values themselves are untouched.
    assert_equal(stars[0], 5663)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
