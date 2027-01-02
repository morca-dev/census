"""The sentence-embedding model mojo_embed embeds with and the console
embeds search queries with: its files, where they are downloaded from, and
the hash of its weights that names its revision (`model_rev`).

A missing file comes from the stack's asset store when that has it, and
otherwise from Hugging Face, after which it is kept in the store
(`morca.assets.fetch_once`), so a stack downloads the model once."""

from std.os.path import exists

from morca.assets import fetch_once

from embedtext import fnv64, hex64


comptime DEFAULT_MODEL = "build/models/bge-small-en-v1.5"
comptime HF_URL = "https://huggingface.co/BAAI/bge-small-en-v1.5/resolve/5c38ec7c405ec4b44b94cc5a9bb96e735b38267a/"
"""Where the model is downloaded from: Hugging Face, pinned to a commit."""
comptime QUERY_PREFIX = "Represent this sentence for searching relevant passages: "
"""What bge models want before a short search query (not before the texts
searched)."""


def model_files() -> List[Tuple[String, String]]:
    """The model's files and the SHA-256 of each, at `HF_URL`'s commit."""
    return [
        ("config.json", "094f8e891b932f2000c92cfc663bac4c62069f5d8af5b5278c4306aef3084750"),
        ("vocab.txt", "07eced375cec144d27c900241f3e339478dec958f92fddbc551f295c992038a3"),
        ("1_Pooling/config.json", "d1caf60c96f5fba2157c0c26b76d80818fad6cf0b8eb5e73ec372ff9818eba5c"),
        ("model.safetensors", "3c9f31665447c8911517620762200d2245a2518d6e7208acc78cd9db317e21ad"),
    ]


def ensure_model(dir: String) raises -> Int:
    """Fetches the files of the model missing from `dir` and returns how many
    those were. A directory that has them all is used as it is, so it can
    hold another model."""
    var fetched = 0
    for ref f in model_files():
        if not exists(String(dir, "/", f[0])):
            _ = fetch_once(String(HF_URL, f[0]), f[1], dir, f[0])
            fetched += 1
    return fetched


def model_rev(dir: String) raises -> String:
    """A hash of the model's weights, which names the model's version."""
    var b: List[UInt8]
    with open(dir + "/model.safetensors", "r") as f:
        b = f.read_bytes()
    return hex64(fnv64(Span(b)))
