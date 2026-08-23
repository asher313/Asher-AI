"""
Asher AI — RAG API v1 (:8800)

Design (no Docker required):
  - Qdrant in EMBEDDED mode (qdrant-client path=...) — file-based vector store
  - fastembed (BAAI/bge-small-en-v1.5, ONNX on CPU) — zero GPU memory cost
  - Simple char-based chunking with overlap (v1; semantic chunking at Stage 3+)

Endpoints:
  POST /ingest  {"docs":[{"id":..., "text":..., "metadata":{...}}]}
  POST /query   {"query":..., "top_k":5, "source":...}
  GET  /stats
Upgrade path: swap embedded Qdrant for the Docker server + add BGE reranker
+ Docling ingestion when OrbStack lands. API shape stays identical.
"""

import hashlib
import os
from typing import Optional

from fastapi import FastAPI
from pydantic import BaseModel
from qdrant_client import QdrantClient
from qdrant_client.models import Distance, PointStruct, VectorParams, Filter, FieldCondition, MatchValue
from fastembed import TextEmbedding

DATA_DIR = os.path.expanduser("~/ai-lab/data/qdrant-local")
COLLECTION = "vault"
EMBED_MODEL = "BAAI/bge-small-en-v1.5"  # 384-dim, ONNX CPU, ~130 MB
CHUNK_CHARS = 1200
CHUNK_OVERLAP = 200

app = FastAPI(title="Asher RAG API")
client = QdrantClient(path=DATA_DIR)
embedder = TextEmbedding(model_name=EMBED_MODEL)

if not client.collection_exists(COLLECTION):
    client.create_collection(
        COLLECTION,
        vectors_config=VectorParams(size=384, distance=Distance.COSINE),
    )


class Doc(BaseModel):
    id: Optional[str] = None
    text: str
    metadata: dict = {}


class IngestReq(BaseModel):
    docs: list[Doc]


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
    if not points:
        return {"ingested_chunks": 0}
    vectors = list(embedder.embed([t for t in texts]))
    client.upsert(
        COLLECTION,
        [
            PointStruct(id=pid, vector=vec.tolist(), payload={"text": txt, **meta})
            for (pid, txt, meta), vec in zip(points, vectors)
        ],
    )
    return {"ingested_chunks": len(points)}


@app.post("/query")
def query(req: QueryReq):
    vec = next(iter(embedder.embed([req.query]))).tolist()
    flt = None
    if req.source:
        flt = Filter(must=[FieldCondition(key="source", match=MatchValue(value=req.source))])
    hits = client.query_points(COLLECTION, query=vec, limit=req.top_k, query_filter=flt).points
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
    info = client.get_collection(COLLECTION)
    return {"chunks": info.points_count, "model": EMBED_MODEL}
