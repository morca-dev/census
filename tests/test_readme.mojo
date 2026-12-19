"""What a README says its project is (`readme.readme_summary`)."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from ecosystem import described
from readme import first_sentence, plain, readme_summary


def test_badges_and_heading() raises:
    assert_equal(
        readme_summary(
            "# Perno-Web\n\n[![CI](https://x.test/a.svg)](https://x.test/ci)\n"
            "[![Version](https://x.test/v)](CHANGELOG.md)\n\n"
            "**Fast, ergonomic, zero-allocation web framework in pure Mojo.**\n\nBuild typed APIs.\n"
        ),
        "Fast, ergonomic, zero-allocation web framework in pure Mojo.",
    )
    # Badges right above the prose, with no blank line.
    assert_equal(readme_summary("[![CI](a)](b)\nA TOML reader and writer for Mojo.\n"), "A TOML reader and writer for Mojo.")


def test_first_sentence() raises:
    assert_equal(
        readme_summary("# x\n\n## Descripción\n\n`x.mojo` es el motor de **Mojo 1.2.0**. Este proyecto\nsigue aquí.\n"),
        "x.mojo es el motor de Mojo 1.2.0.",
    )
    assert_equal(first_sentence("Parses formats, e.g. JSON. Fast."), "Parses formats, e.g. JSON.")
    assert_equal(first_sentence("No end"), "No end")
    assert_equal(first_sentence(""), "")
    # A sentence over two lines.
    assert_equal(readme_summary("A reader for\nthe [TOML](https://toml.io) format.\n"), "A reader for the TOML format.")


def test_passed_over() raises:
    var said = "Kernels for sparse attention in Mojo."
    for before in [
        "---\ntitle: A long enough title here\n---\n",
        "<p align=\"center\">\n  <b>Something in bold HTML here</b>\n</p>\n\n",
        "<!-- a comment that goes on\nover several lines of words -->\n",
        "A heading that is underlined\n====\n",
        "```sh\npixi add something-or-other\n```\n",
        "~~~\nsome code that is long enough\n~~~\n",
        "- a list item that is long enough\n1. another that is long enough\n\n",
        "> a quotation that is long enough\n\n",
        "| a table | that is long enough |\n|---|---|\n",
        "[English](a.md) | [Documentation](b.md) | [Chinese](c.md)\n\n",
        "Short.\n\n",
    ]:
        assert_equal(readme_summary(String(before, said, "\n")), said, String(before))


def test_nothing_to_say() raises:
    assert_equal(readme_summary(""), "")
    assert_equal(readme_summary("# only-a-title\n"), "")
    assert_equal(readme_summary("```\nnever closed, all code from here on\n"), "")
    assert_equal(readme_summary("<!-- never closed, all a comment\nfrom here on\n"), "")


def test_plain() raises:
    assert_equal(plain("Uses [`flare`](https://x.test/a_(b)) and `a*b` <br> here")[0], "Uses flare and a*b  here")
    assert_equal(plain("An [open bracket, 3 < 4")[0], "An [open bracket, 3 < 4")
    assert_false(plain("[a](b) · [c](d)")[1])
    assert_true(plain("see [a](b)")[1])
    assert_false(plain("🔥 [a](b) • [c](d) — [e](f)")[1])
    assert_true(plain("中文 [a](b)")[1])


def test_described_keeps_the_description() raises:
    # With a description GitHub isn't asked: this repository can't exist.
    assert_equal(described("no such/repo", "A TOML\nreader"), "A TOML reader")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
