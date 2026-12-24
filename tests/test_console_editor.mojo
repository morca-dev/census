"""The console's spotlight editor (`console_editor`) through the console's
router: logging in through the morca UI (a stand-in,
tests/fake_morca_ui.py), saving and ordering the queue
(`spotlight_queue`, in a scratch directory), the blogs page
(`/editor/blogs`, `blog_list`), and what is refused."""

from std.memory.alloc import unsafe_alloc
from std.os import getenv, setenv
from std.os.path import exists
from std.subprocess import run
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from std.time import sleep

from flare.http import Request, Response, Router

from checks import CheckRun
from console_cache import Cache
from console_live import LiveData
from console_routes import console_router
from model import Library
from querymodel import QueryModel
from blog_list import load_feeds, load_hidden
from spotlight_queue import load, load_all, queue_root
from swap import Swap

comptime HOST = "mojourney.test"


def _dir() -> String:
    return String(getenv("TMPDIR", "/tmp").rstrip("/"), "/census-test-editor")


def _setup() raises:
    """Starts the stand-in UI once, and points the console at it and at a
    scratch queue."""
    var dir = _dir()
    var port_file = String(dir, "/port")
    if not exists(port_file):
        _ = run(
            String(
                "mkdir -p '", dir, "'; python3 -u tests/fake_morca_ui.py '", port_file,
                "' < /dev/null > /dev/null 2>&1 & echo $! > '", dir, "/pid'",
            )
        )
        for _ in range(200):
            if exists(port_file):
                break
            sleep(0.05)
    with open(port_file, "r") as f:
        _ = setenv("CONSOLE_UI_URL", String("http://127.0.0.1:", f.read().strip()))
    _ = setenv("CONSOLE_EDITOR_DIR", String(dir, "/editor"))
    _ = setenv("MORCA_WAREHOUSE", String(dir, "/warehouse"))


def before_tests() raises:
    var dir = _dir()
    if exists(String(dir, "/pid")):
        _ = run(String("kill $(cat '", dir, "/pid') 2>/dev/null; true"))
    _ = run(String("rm -rf '", dir, "'"))


def after_tests() raises:
    before_tests()


def _lib(repo: String, stars: Int64) -> Library:
    return Library(
        repo, "A library", 1_700_000_000_000_000, 1_700_000_000_000_000, "language", stars, 3, "MIT",
        100, 4, 1_700_000_000_000_000, 1_710_000_000_000_000, 2_000, 10, "pixi", "25.1",
        List[String](), 0, 1, 2, False, "ok", "", "pixi.lock", "", "", -1, List[String](),
        List[String](), List[String](), List[String](), List[String](), "rattler", repo,
        List[String](),
    )


def _router() raises -> Router:
    _setup()
    var c = Cache()
    c.ready = True
    c.libs.append(_lib("acme/json", 42))
    c.libs.append(_lib("acme/http", 7))
    c.libs.append(_lib("acme/deleted", 3))
    c.libs[2].state = "gone"
    var p = unsafe_alloc[Swap[Cache]](1)
    p.unsafe_write(Swap[Cache](c^))
    var pc = unsafe_alloc[Swap[CheckRun]](1)
    pc.unsafe_write(Swap[CheckRun](CheckRun()))
    var pm = unsafe_alloc[Swap[QueryModel]](1)
    pm.unsafe_write(Swap[QueryModel](QueryModel()))
    var pl = unsafe_alloc[Swap[LiveData]](1)
    pl.unsafe_write(Swap[LiveData](LiveData()))
    return console_router(Int(p), Int(pc), Int(pm), Int(pl))


def _req(
    method: String, url: String, body: String = "", cookie: String = "", origin: String = ""
) raises -> Request:
    var r = Request(method, url, List[UInt8](body.as_bytes()))
    r.headers.set("Host", HOST)
    if cookie:
        r.headers.set("Cookie", cookie)
    if origin:
        r.headers.set("Origin", origin)
    if body:
        r.headers.set("Content-Type", "application/x-www-form-urlencoded")
    return r^


def _body(resp: Response) -> String:
    return String(StringSpan(unsafe_from_utf8=Span(resp.body)))


comptime ORIGIN = "https://mojourney.test"


def _login(r: Router) raises -> String:
    """The `census_editor` cookie a good login sets."""
    var resp = r.serve(_req("POST", "/editor/login", "name=marius&password=right&next=%2Feditor%2Fspotlights", origin=ORIGIN))
    assert_equal(resp.status, 303)
    assert_equal(resp.headers.get("Location"), "/editor/spotlights")
    assert_equal(resp.headers.get("Cache-Control"), "private, no-store")
    var set = resp.headers.get_all("Set-Cookie")
    assert_equal(len(set), 2)
    assert_true(set[0].startswith("census_editor=marius:tok-marius; Path=/editor; HttpOnly; SameSite=Strict"))
    assert_true(set[0].endswith("; Secure"))
    assert_true(set[1].startswith("census_editor_hint=1; Path=/;"))
    return "census_editor=marius:tok-marius"


def test_login() raises:
    var r = _router()
    # Not logged in: the pages send you to log in, and come back.
    var resp = r.serve(_req("GET", "/editor/spotlight/acme/json"))
    assert_equal(resp.status, 303)
    assert_equal(resp.headers.get("Location"), "/editor/login?next=/editor/spotlight/acme/json")
    resp = r.serve(_req("GET", "/editor/login?next=/editor/spotlight/acme/json"))
    assert_equal(resp.status, 200)
    assert_true("value='/editor/spotlight/acme/json'" in _body(resp))
    # A wrong password: the morca UI's message, no cookie.
    resp = r.serve(_req("POST", "/editor/login", "name=marius&password=wrong", origin=ORIGIN))
    assert_equal(resp.status, 401)
    assert_true("Wrong name or password." in _body(resp))
    assert_equal(len(resp.headers.get_all("Set-Cookie")), 0)
    var ck = _login(r)
    resp = r.serve(_req("GET", "/editor/spotlights", cookie=ck))
    assert_equal(resp.status, 200)
    assert_true("Editor: marius" in _body(resp))
    assert_true("The queue is empty." in _body(resp))
    # A token the UI doesn't take is no login.
    resp = r.serve(_req("GET", "/editor/spotlights", cookie="census_editor=marius:forged"))
    assert_equal(resp.status, 303)


def test_refused() raises:
    var r = _router()
    var ck = _login(r)
    # A form from another site, or with no Origin, is refused.
    var resp = r.serve(_req("POST", "/editor/spotlight/acme/json", "action=save&text=hi&priority=1", ck, "https://evil.test"))
    assert_equal(resp.status, 403)
    resp = r.serve(_req("POST", "/editor/spotlight/acme/json", "action=save&text=hi&priority=1", ck))
    assert_equal(resp.status, 403)
    # Not in the census: no page, and nothing saved.
    resp = r.serve(_req("GET", "/editor/spotlight/nobody/nothing", cookie=ck))
    assert_equal(resp.status, 404)
    assert_false(load(queue_root(), "nobody/nothing"))
    # Next only goes to an editor page.
    resp = r.serve(_req("POST", "/editor/login", "name=a&password=right&next=https%3A%2F%2Fevil.test", origin=ORIGIN))
    assert_equal(resp.headers.get("Location"), "/editor/spotlights")


def test_save_and_order() raises:
    var r = _router()
    var ck = _login(r)
    var resp = r.serve(_req("GET", "/editor/spotlight/acme/json", cookie=ck))
    assert_equal(resp.status, 200)
    assert_true("Not queued." in _body(resp))
    # Another case of the name is the same library.
    resp = r.serve(_req("GET", "/editor/spotlight/ACME/Json", cookie=ck))
    assert_equal(resp.headers.get("Location"), "/editor/spotlight/acme/json")
    resp = r.serve(_req(
        "POST", "/editor/spotlight/acme/json",
        "action=save&priority=2&text=%23+Title%0D%0AFirst+para+%3Cb%3E.%0D%0A%0D%0ASecond+para.",
        ck, ORIGIN,
    ))
    assert_equal(resp.status, 303)
    assert_equal(resp.headers.get("Location"), "/editor/spotlight/acme/json?saved=1")
    var q = load(queue_root(), "acme/json").value().copy()
    assert_equal(q.text, "Title First para <b>.\n\nSecond para.")
    assert_equal(q.priority, 2)
    assert_equal(q.saved_by, "marius")
    resp = r.serve(_req("GET", "/editor/spotlight/acme/json?saved=1", cookie=ck))
    var page = _body(resp)
    assert_true("Saved to the queue." in page)
    assert_true("Queued with priority 2, saved by marius" in page)
    assert_true("First para &lt;b&gt;." in page)  # escaped in the textarea and the preview
    assert_true("<h2>Spotlight: acme/json</h2>" in page)
    assert_true(" · 42 stars · 3 forks · " in page)  # the preview's line of facts
    # A second entry, then priorities from the queue page.
    _ = r.serve(_req("POST", "/editor/spotlight/acme/http", "action=save&priority=1&text=HTTP+text.", ck, ORIGIN))
    assert_equal(load_all(queue_root())[0].repo, "acme/json")
    resp = r.serve(_req("POST", "/editor/spotlights", "p%3Aacme%2Fjson=0&p%3Aacme%2Fhttp=5", ck, ORIGIN))
    assert_equal(resp.headers.get("Location"), "/editor/spotlights?saved=1")
    var all = load_all(queue_root())
    assert_equal(all[0].repo, "acme/http")
    assert_equal(all[0].priority, 5)
    assert_equal(all[1].priority, 0)
    page = _body(r.serve(_req("GET", "/editor/spotlights?saved=1", cookie=ck)))
    assert_true("The next weekly run takes <a href='/editor/spotlight/acme/http'>" in page)
    assert_true("Parked" in page)
    assert_true("<a href='/editor/spotlight/acme/json' aria-label='Edit acme/json'>Edit</a>" in page)
    # Remove.
    _ = r.serve(_req("POST", "/editor/spotlight/acme/http", "action=remove", ck, ORIGIN))
    assert_false(load(queue_root(), "acme/http"))
    page = _body(r.serve(_req("GET", "/editor/spotlights", cookie=ck)))
    assert_true("Nothing queued is left" in page)
    # A draft is asked for and shows as pending (no worker runs here).
    _ = r.serve(_req("POST", "/editor/spotlight/acme/http", "action=draft", ck, ORIGIN))
    resp = r.serve(_req("GET", "/editor/spotlight/acme/http", cookie=ck))
    assert_true("Drafting with GLM 5.3" in _body(resp))
    assert_equal(resp.headers.get("Refresh"), "5")


def test_add_completes() raises:
    var r = _router()
    var ck = _login(r)
    var page = _body(r.serve(_req("GET", "/editor/spotlights", cookie=ck)))
    assert_true("<input name=repo list=libraries " in page)
    # Every library the cache has, in its order; not one GitHub no longer has.
    assert_true(
        "<datalist id=libraries><option value='acme/json'><option value='acme/http'></datalist>" in page
    )


def test_blogs() raises:
    var r = _router()
    # Behind the login, as the spotlight pages.
    var resp = r.serve(_req("GET", "/editor/blogs"))
    assert_equal(resp.headers.get("Location"), "/editor/login?next=/editor/blogs")
    resp = r.serve(_req("POST", "/editor/blogs", "action=hide&link=https%3A%2F%2Fa.test%2Fp"))
    assert_equal(resp.status, 403)
    var ck = _login(r)
    var page = _body(r.serve(_req("GET", "/editor/blogs", cookie=ck)))
    # The seeds, before the editor changes anything; no posts yet.
    assert_true("https://www.modular.com/blog/rss.xml" in page, page)
    assert_true("https://morca.dev/blog/rss.xml" in page, page)
    assert_true("None yet: blog_feeds hasn't stored any." in page, page)
    assert_true("<a href='/editor/blogs'>Blogs</a>" in page, page)
    # Add, pause, resume, remove.
    resp = r.serve(_req(
        "POST", "/editor/blogs",
        "action=add&url=https%3A%2F%2Fblog.test%2Fatom.xml&name=A+blog&site=https%3A%2F%2Fblog.test%2F", ck, ORIGIN,
    ))
    assert_equal(resp.headers.get("Location"), "/editor/blogs?msg=added")
    var feeds = load_feeds(queue_root())
    assert_equal(len(feeds), 3)
    assert_equal(feeds[2].name, "A blog")
    assert_equal(feeds[2].added_by, "marius")
    resp = r.serve(_req("POST", "/editor/blogs", "action=add&url=https%3A%2F%2Fblog.test%2Fatom.xml&name=Again", ck, ORIGIN))
    assert_equal(resp.headers.get("Location"), "/editor/blogs?msg=dup")
    resp = r.serve(_req("POST", "/editor/blogs", "action=add&url=javascript%3Ax&name=Bad", ck, ORIGIN))
    assert_equal(resp.headers.get("Location"), "/editor/blogs?msg=bad")
    _ = r.serve(_req("POST", "/editor/blogs", "action=pause&url=https%3A%2F%2Fmorca.dev%2Fblog%2Frss.xml", ck, ORIGIN))
    assert_false(load_feeds(queue_root())[1].active)
    page = _body(r.serve(_req("GET", "/editor/blogs?msg=saved", cookie=ck)))
    assert_true("Paused" in page, page)
    assert_true("value='resume'" in page, page)
    _ = r.serve(_req("POST", "/editor/blogs", "action=resume&url=https%3A%2F%2Fmorca.dev%2Fblog%2Frss.xml", ck, ORIGIN))
    assert_true(load_feeds(queue_root())[1].active)
    _ = r.serve(_req("POST", "/editor/blogs", "action=remove&url=https%3A%2F%2Fblog.test%2Fatom.xml", ck, ORIGIN))
    assert_equal(len(load_feeds(queue_root())), 2)
    # Hide and unhide a post.
    resp = r.serve(_req("POST", "/editor/blogs", "action=hide&link=https%3A%2F%2Fwww.modular.com%2Fblog%2Fx", ck, ORIGIN))
    assert_equal(resp.headers.get("Location"), "/editor/blogs?msg=saved")
    assert_true("https://www.modular.com/blog/x" in load_hidden(queue_root()))
    _ = r.serve(_req("POST", "/editor/blogs", "action=unhide&link=https%3A%2F%2Fwww.modular.com%2Fblog%2Fx", ck, ORIGIN))
    assert_equal(len(load_hidden(queue_root())), 0)


def test_logout() raises:
    var r = _router()
    var ck = _login(r)
    var resp = r.serve(_req("POST", "/editor/logout", "", ck, ORIGIN))
    assert_equal(resp.status, 303)
    var set = resp.headers.get_all("Set-Cookie")
    assert_true(set[0].startswith("census_editor=; Path=/editor;"))
    assert_true("Max-Age=0" in set[0])
    # The token is revoked at the UI: the old cookie no longer logs in.
    resp = r.serve(_req("GET", "/editor/spotlights", cookie=ck))
    assert_equal(resp.status, 303)


def main() raises:
    before_tests()
    var failed = False
    try:
        TestSuite.discover_tests[__functions_in_module()]().run()
    except e:
        failed = True
        print(e)
    after_tests()
    if failed:
        raise Error("tests failed")
