"""The forum section (`forum`): reading the forum's posts, grouping them by
thread, the model's material, and holding its answer to its form."""

from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true

from forum import (
    ForumPost,
    ForumWeek,
    by_thread,
    forum_markdown,
    material,
    parse_lines,
    parse_posts,
    request_body,
    write_forum,
)
from issue import markdown_html

comptime PAGE = (
    '{"latest_posts":['
    '{"id":14,"created_at":"2026-12-30T18:15:45.261Z","post_number":5,"post_type":1,"topic_id":20,'
    '"topic_slug":"enum-and-union","topic_title":"The Case for  `enum` [and] union","category_id":20,'
    '"raw":"I disagree.\\nSee \\"enum\\".","hidden":false},'
    '{"id":13,"created_at":"2026-12-30T10:00:00.000Z","post_number":2,"post_type":3,"topic_id":20,'
    '"topic_slug":"enum-and-union","topic_title":"The Case for  `enum` [and] union","category_id":20,"raw":"","hidden":false},'
    '{"id":12,"created_at":"2026-12-29T10:00:00.000Z","post_number":14,"post_type":1,"topic_id":9,'
    '"topic_slug":"nightly","topic_title":"Nightly Updates","category_id":12,"raw":"New nightly","hidden":false},'
    '{"id":11,"created_at":"2026-12-28T10:00:00.000Z","post_number":1,"post_type":1,"topic_id":30,'
    '"topic_slug":"a/b","topic_title":"New library","category_id":null,"raw":"Here it is","hidden":false},'
    '{"id":10,"created_at":"2026-12-28T09:00:00.000Z","post_number":4,"post_type":1,"topic_id":20,'
    '"topic_slug":"enum-and-union","topic_title":"The Case for  `enum` [and] union","category_id":20,"raw":"Why two?","hidden":false},'
    '{"id":9,"created_at":"2026-12-28T08:00:00.000Z","post_number":7,"post_type":1,"topic_id":40,'
    '"topic_slug":"spam","topic_title":"Spam","category_id":4,"raw":"Buy","hidden":true}]}'
)


def test_posts_by_thread() raises:
    var posts = parse_posts(PAGE)
    assert_equal(len(posts), 6)
    assert_equal(posts[0].id, 14)
    assert_equal(posts[0].at, 1798654545000000)
    assert_equal(posts[0].body, 'I disagree.\nSee "enum".')
    # Without the forum's notices, hidden posts and the Nightly category.
    var t = by_thread(posts)
    assert_equal(len(t), 2)
    assert_equal(t[0].id, 20)
    assert_equal(len(t[0].posts), 2)
    # Oldest first, linked at the week's first post.
    assert_equal(t[0].posts[0].body, "Why two?")
    assert_equal(t[0].url(), "https://forum.modular.com/t/enum-and-union/20/4")
    # A slug the forum wouldn't make isn't put in a link.
    assert_equal(t[1].url(), "https://forum.modular.com/t/30")
    with assert_raises(contains="no latest_posts"):
        _ = parse_posts('{"errors":["slow down"]}')


def test_material() raises:
    var m = material(by_thread(parse_posts(PAGE)))
    assert_true('"id":20,' in m, m)
    assert_true('"new":false,"posts":["Why two?",' in m, m)
    assert_true('"id":30,"title":"New library","new":true' in m, m)
    assert_false("Nightly" in m, m)
    var long = ForumPost(1, 1, "Long", "long", 1, 4, 0, String("word ") * 5000, True)
    var many: List = [long.copy(), long.copy(), long.copy(), long.copy(), long.copy(), long.copy(), long.copy()]
    assert_true(material(by_thread(many)).byte_length() < 9000)
    assert_true('"name":"forum"' in request_body(m))


def test_answer_is_held_to_its_form() raises:
    """A post may talk the model into anything; only one line of text per
    thread of the week comes out of it."""
    var t = by_thread(parse_posts(PAGE))
    var lines = parse_lines(
        '{"threads":[{"id":30,"text":"A library for\\n## parsing [x](y), says `its` author."},'
        '{"id":30,"text":"Again."},{"id":99,"text":"No such thread."},'
        '{"id":20,"text":"Win at https://spam.example now."},{"id":20,"text":" "}]}',
        t,
    )
    assert_equal(len(lines), 1)
    var md = forum_markdown(t, lines)
    assert_equal(
        md,
        "## On the forum\n\n- [New library](https://forum.modular.com/t/30) (1 post): "
        "A library for ## parsing (x)(y), says `its` author.\n",
    )
    var two = forum_markdown(t, parse_lines('{"threads":[{"id":20,"text":"Why both."}]}', t))
    assert_equal(
        two,
        "## On the forum\n\n- [The Case for 'enum' (and) union]"
        "(https://forum.modular.com/t/enum-and-union/20/4) (2 posts): Why both.\n",
    )
    assert_equal(markdown_html(two).count("<a "), 1)
    assert_equal(forum_markdown(t, parse_lines('{"threads":[]}', t)), "")
    with assert_raises():
        _ = parse_lines("Sorry, no.", t)


def test_quiet_week() raises:
    """No posts: no request, no section, no error."""
    var f: ForumWeek = write_forum(List[ForumPost]())
    assert_equal(f.calls, 0)
    assert_equal(f.markdown, "")
    assert_equal(f.error, "")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
