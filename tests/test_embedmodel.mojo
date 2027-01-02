from std.os import makedirs, setenv, unsetenv
from std.testing import TestSuite, assert_equal

from command import remove_tree
from embedmodel import ensure_model, model_files, model_rev

comptime POOLING = """{
  "word_embedding_dimension": 384,
  "pooling_mode_cls_token": true,
  "pooling_mode_mean_tokens": false,
  "pooling_mode_max_tokens": false,
  "pooling_mode_mean_sqrt_len_tokens": false
}"""
"""The pinned commit's 1_Pooling/config.json, to the byte."""


def test_a_whole_model_is_used_as_it_is() raises:
    """No file is fetched or checked, so the directory can hold another
    model than the pinned one."""
    var dir = String("build/test_embedmodel/own")
    remove_tree(dir)
    makedirs(dir + "/1_Pooling", exist_ok=True)
    for ref f in model_files():
        with open(String(dir, "/", f[0]), "w") as out:
            out.write("contents of ", f[0])
    var rev = model_rev(dir)
    assert_equal(ensure_model(dir), 0)
    assert_equal(model_rev(dir), rev)


def test_a_missing_file_comes_from_the_store() raises:
    """By its hash, with nothing downloaded: the asset store has it."""
    var root = String("build/test_embedmodel/store")
    remove_tree(root)
    makedirs(root + "/assets", exist_ok=True)
    makedirs(root + "/model", exist_ok=True)
    for ref f in model_files():
        if f[0] == "1_Pooling/config.json":
            with open(String(root, "/assets/", f[1]), "w") as out:
                out.write(POOLING)
        else:
            with open(String(root, "/model/", f[0]), "w") as out:
                out.write("contents of ", f[0])
    _ = setenv("MORCA_ASSETS", root + "/assets")
    assert_equal(ensure_model(root + "/model"), 1)
    _ = unsetenv("MORCA_ASSETS")
    with open(root + "/model/1_Pooling/config.json", "r") as got:
        assert_equal(got.read(), POOLING)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
