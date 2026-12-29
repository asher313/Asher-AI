"""
Asher AI — knowledge service (:8800)

Embedded Qdrant (files on disk, no Docker) + bge-small embeddings and a
cross-encoder reranker, both ONNX on the CPU, so they cost no GPU memory.

  POST /ingest  {"docs":[{"id":..., "text":..., "metadata":{...}}]}
                Replaces everything stored for each doc id.
  POST /prune   {"root":..., "keep":[ids]}  Forget files gone from a folder.
  POST /reset   Forget everything.
  POST /query   {"query":..., "top_k":5, "source":...}
  GET  /stats
"""

import hashlib
import math
import os
import threading
from typing import Optional

from fastapi import FastAPI
from pydantic import BaseModel
from qdrant_client import QdrantClient
from qdrant_client.models import (
    Distance, FieldCondition, Filter, FilterSelector, IsEmptyCondition,
    MatchAny, MatchValue, PayloadField, PointStruct, VectorParams,
)
from fastembed import TextEmbedding
from fastembed.rerank.cross_encoder import TextCrossEncoder

DATA_DIR = os.environ.get("RAG_DATA_DIR") or os.path.expanduser("~/ai-lab/data/qdrant-local")
COLLECTION = "vault"
EMBED_MODEL = "BAAI/bge-small-en-v1.5"  # 384-dim, ONNX CPU, ~130 MB
CHUNK_CHARS = 1200
CHUNK_OVERLAP = 200

app = FastAPI(title="Asher RAG API")
client = QdrantClient(path=DATA_DIR)
embedder = TextEmbedding(model_name=EMBED_MODEL)
RERANK_MODEL = "jinaai/jina-reranker-v2-base-multilingual"
reranker = TextCrossEncoder(model_name=RERANK_MODEL)  # ONNX, CPU

# FastAPI runs these handlers on a thread pool; embedded Qdrant is not thread-safe.
lock = threading.Lock()


def ensure_collection():
    if not client.collection_exists(COLLECTION):
        client.create_collection(
            COLLECTION,
            vectors_config=VectorParams(size=384, distance=Distance.COSINE),
        )


ensure_collection()


class Doc(BaseModel):
    id: Optional[str] = None
    text: str
    metadata: dict = {}


class IngestReq(BaseModel):
    docs: list[Doc]


class PruneReq(BaseModel):
    root: str
    keep: list[str]


class QueryReq(BaseModel):
    query: str
    top_k: int = 5
    source: Optional[str] = None  # filter by metadata.source


def chunk(text: str) -> list[str]:
    text = text.strip()
    if len(text) <= CHUNK_CHARS:
        return [text] if text else []
    out, i = [], 0
    while i < len(text):
        out.append(text[i : i + CHUNK_CHARS])
        i += CHUNK_CHARS - CHUNK_OVERLAP
    return out


@app.post("/ingest")
def ingest(req: IngestReq):
    points, texts = [], []
    for doc in req.docs:
        doc_id = doc.id or hashlib.sha1(doc.text[:200].encode()).hexdigest()[:16]
        for n, piece in enumerate(chunk(doc.text)):
            pid = int(hashlib.sha1(f"{doc_id}:{n}".encode()).hexdigest()[:15], 16)
            texts.append(piece)
            points.append((pid, piece, {**doc.metadata, "doc_id": doc_id, "chunk": n}))
    # Embed first: if that fails, the stored version of the note stays searchable.
    vectors = list(embedder.embed(texts)) if texts else []
    doc_ids = list({doc.id for doc in req.docs if doc.id})
    with lock:
        # A shortened note leaves chunks past its new end, so clear before writing.
        if doc_ids:
            client.delete(COLLECTION, FilterSelector(filter=Filter(
                must=[FieldCondition(key="doc_id", match=MatchAny(any=doc_ids))])))
        if points:
            client.upsert(COLLECTION, [
                PointStruct(id=pid, vector=vec.tolist(), payload={"text": txt, **meta})
                for (pid, txt, meta), vec in zip(points, vectors)
            ])
    return {"ingested_chunks": len(points)}


@app.post("/prune")
def prune(req: PruneReq):
    """Remove files that were indexed from `root` but are no longer there."""
    gone = Filter(
        must=[FieldCondition(key="root", match=MatchValue(value=req.root))],
        must_not=[FieldCondition(key="doc_id", match=MatchAny(any=req.keep))] if req.keep else None,
    )
    with lock:
        removed = client.count(COLLECTION, count_filter=gone).count
        if removed:
            client.delete(COLLECTION, FilterSelector(filter=gone))
    return {"removed_chunks": removed}


@app.post("/reset")
def reset():
    with lock:
        client.delete_collection(COLLECTION)
        ensure_collection()
    return {"ok": True}


@app.post("/query")
def query(req: QueryReq):
    vec = next(iter(embedder.embed([req.query]))).tolist()
    flt = None
    if req.source:
        flt = Filter(must=[FieldCondition(key="source", match=MatchValue(value=req.source))])
    # Stage 1: dense retrieval, over-fetch 4x
    with lock:
        hits = client.query_points(COLLECTION, query=vec, limit=max(req.top_k * 4, 20), query_filter=flt).points
    # Stage 2: cross-encoder rerank (the biggest free quality lift in RAG)
    if len(hits) > req.top_k:
        docs = [h.payload.get("text", "") for h in hits]
        scores = list(reranker.rerank(req.query, docs))
        ranked = sorted(zip(hits, scores), key=lambda x: x[1], reverse=True)[: req.top_k]
        hits = [h for h, s in ranked]
        for h, s in ranked:
            h.score = float(1 / (1 + math.exp(-s)))  # sigmoid → 0..1 scale for the UI filter
    return {
        "results": [
            {
                "text": h.payload.get("text", ""),
                "score": h.score,
                "source": h.payload.get("source", ""),
                "doc_id": h.payload.get("doc_id", ""),
            }
            for h in hits
        ]
    }


@app.get("/stats")
def stats():
    # "legacy" = indexed before folders were tracked, so /prune cannot see them.
    untracked = Filter(must=[IsEmptyCondition(is_empty=PayloadField(key="root"))])
    with lock:
        total = client.count(COLLECTION).count
        legacy = client.count(COLLECTION, count_filter=untracked).count
    return {"chunks": total, "legacy_chunks": legacy, "model": EMBED_MODEL, "reranker": RERANK_MODEL}
