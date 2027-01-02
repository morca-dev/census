"""Incidental Mojo: a repository the census counts that has almost no Mojo in
it, such as a collection of exercises in many languages where one pushed
commit added a `.mojo` file.

mojo_repos accepts a repository by one of three checks (`detect.verify`):
GitHub says its main language is Mojo (`language`), a `pixi.toml` or
`mojoproject.toml` names a Mojo package (`manifest ...`), or a pushed commit
changed a `.mojo` or `.🔥` file (`push`). The first two say the repository
is a Mojo project; the third only that it has some Mojo. A repository is
incidental when it entered by `push` alone (GitHub's search, which gives
`language:Mojo` repositories, didn't give it either, it publishes nothing on
mojo-forge (no `forge` signal), and its name and
description don't say Mojo: no `name` or `description` signal) and its
history, once read, has fewer than `INCIDENTAL_LINES` lines of Mojo at its
last commit.

Incidental repositories stay in the data and keep their pages; the Repos
table, the Overview's numbers and top tables and the MCP `list_repos` tool
leave them out unless asked (`?incidental=1`, `incidental: true`)."""

comptime INCIDENTAL_LINES = Int64(50)
"""Below this many lines of Mojo at its last commit, a repository that
entered only by a pushed commit is incidental."""


def how_of(found_by: String) -> String:
    """The check that accepted the repository: what mojo.repos' `found_by`
    (`signals / how`, e.g. `name,push / push`) has after ` / `; all of it
    when there is no ` / `."""
    var at = found_by.find(" / ").or_else(-1)
    if at < 0:
        return String(found_by.strip())
    return String(found_by[byte = at + 3 :].strip())


def signals_of(found_by: String) -> List[String]:
    """The signals the candidate had (`name`, `description`, `push`,
    `search`, ...): what `found_by` has before ` / `, split at commas."""
    var out = List[String]()
    var at = found_by.find(" / ").or_else(-1)
    var head = String(found_by[byte=:at]) if at >= 0 else String()
    for part in head.split(","):
        var s = String(part.strip())
        if s.byte_length() > 0:
            out.append(s^)
    return out^


def push_only(found_by: String) -> Bool:
    """Whether the repository entered only by a pushed commit: accepted by
    `push`, not given by GitHub's search for `language:Mojo`, not publishing
    on mojo-forge, and with no
    `name` or `description` signal (its name or description says Mojo, so it
    is a Mojo repository however little code it has yet)."""
    if how_of(found_by) != "push":
        return False
    for ref s in signals_of(found_by):
        if s == "search" or s == "name" or s == "description" or s == "forge":
            return False
    return True


def is_incidental(found_by: String, mojo_lines: Int64, commits: Int) -> Bool:
    """Whether a repository counts as incidental Mojo (the module's rule).
    One whose history isn't read yet (`commits` 0) isn't: its lines aren't
    known."""
    return commits > 0 and mojo_lines < INCIDENTAL_LINES and push_only(found_by)


def incidental_why(mojo_lines: Int64) -> String:
    """Why a repository is incidental, as a sentence for its page and
    `get_repo`."""
    return String(
        "It entered the census only through a pushed commit that changed a .mojo file (GitHub didn't",
        " say its main language is Mojo, no pixi.toml or mojoproject.toml names a Mojo package, and its",
        " name and description don't mention Mojo),",
        " and it has ", mojo_lines, " line" if mojo_lines == 1 else " lines", " of Mojo now, under ",
        INCIDENTAL_LINES, ". It is left out of the rankings and the overview's numbers by default.",
    )


def without_incidental(values: List[Int64], incidental: List[Bool]) -> List[Int64]:
    """`values` with each incidental repository's set to 0, so the top
    tables' `overview.top_gains`, which passes over values of 0 and less,
    ranks none of them."""
    var out = values.copy()
    for i in range(min(len(out), len(incidental))):
        if incidental[i]:
            out[i] = 0
    return out^
