"""Knowledge service + indexer, against a real embedded Qdrant and a fake embedder."""

import importlib.util
import pathlib
import sys
import types

import numpy as np
import pytest
from fastapi.testclient import TestClient

ROOT = pathlib.Path(__file__).parent.parent


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class FakeEmbedding:
    def __init__(self, **_):
        pass

    def embed(self, texts):
        for t in texts:
            v = np.full(384, 0.01)
            for word in t.lower().split():
                v[sum(word.encode()) % 384] += 1
            yield v


class FakeReranker:
    def __init__(self, **_):
        pass

    def rerank(self, query, docs):
        # Longest overlap with the query wins; enough to exercise the code path.
        for d in docs:
            yield float(len(set(d.lower().split()) & set(query.lower().split())))


@pytest.fixture
def env(tmp_path, monkeypatch):
    monkeypatch.setenv("RAG_DATA_DIR", str(tmp_path / "db"))
    monkeypatch.setitem(sys.modules, "fastembed", types.SimpleNamespace(TextEmbedding=FakeEmbedding))
    monkeypatch.setitem(
        sys.modules,
        "fastembed.rerank.cross_encoder",
        types.SimpleNamespace(TextCrossEncoder=FakeReranker),
    )
    service = load("rag_app", ROOT / "rag/app.py")
    http = TestClient(service.app)
    indexer = load("index_notes", ROOT / "bin/index_notes.py")

    def call(_rag, path, body=None):
        r = http.get(path) if body is None else http.post(path, json=body)
        r.raise_for_status()
        return r.json()

    monkeypatch.setattr(indexer, "call", call)
    notes = tmp_path / "notes"
    notes.mkdir()
    yield indexer, call, notes
    service.client.close()


def sources(call, query="note"):
    return {r["source"] for r in call("", "/query", {"query": query, "top_k": 50})["results"]}


def test_shortened_and_deleted_notes_are_forgotten(env):
    indexer, call, notes = env
    (notes / "long.md").write_text("note word " * 500)
    (notes / "gone.md").write_text("note about something else entirely, soon deleted")
    indexer.main([str(notes)])
    before = call("", "/stats")["chunks"]
    assert before > 3

    (notes / "long.md").write_text("note word " * 10)
    (notes / "gone.md").unlink()
    indexer.main([str(notes)])
    assert call("", "/stats")["chunks"] == 1
    assert sources(call) == {"long.md"}


def test_reindexing_is_idempotent_and_folders_are_independent(env, tmp_path):
    indexer, call, notes = env
    other = tmp_path / "other"
    other.mkdir()
    for folder in (notes, other):  # same relative path in both
        (folder / "a.md").write_text(f"note in {folder.name}, long enough to be indexed")
    indexer.main([str(notes)])
    indexer.main([str(other)])
    indexer.main([str(notes)])
    assert call("", "/stats")["chunks"] == 2


def test_a_failed_scan_changes_nothing(env, monkeypatch):
    indexer, call, notes = env
    (notes / "a.md").write_text("note that must survive a permissions error")
    indexer.main([str(notes)])

    def denied(_folder):
        raise PermissionError(1, "Operation not permitted", str(notes))

    monkeypatch.setattr(indexer, "scan", denied)
    with pytest.raises(SystemExit):
        indexer.main(["--rebuild", str(notes)])
    assert call("", "/stats")["chunks"] == 1


def test_unreadable_file_keeps_its_old_entry(env):
    indexer, call, notes = env
    (notes / "a.md").write_text("note that later becomes unreadable for a while")
    (notes / "b.md").write_text("note that stays perfectly readable throughout")
    indexer.main([str(notes)])
    (notes / "a.md").write_bytes(b"\xff\xfe\xff not utf-8")
    indexer.main([str(notes)])
    assert sources(call) == {"a.md", "b.md"}


def test_rebuild_clears_entries_from_the_old_index(env, capsys):
    indexer, call, notes = env
    call("", "/ingest", {"docs": [{"id": "a.md", "text": "old entry", "metadata": {"source": "a.md"}}]})
    (notes / "a.md").write_text("note that was indexed by the previous version")
    indexer.main([str(notes)])
    assert "--rebuild" in capsys.readouterr().out
    assert call("", "/stats") ["chunks"] == 2
    indexer.main(["--rebuild", str(notes)])
    assert call("", "/stats")["legacy_chunks"] == 0
    assert call("", "/stats")["chunks"] == 1
