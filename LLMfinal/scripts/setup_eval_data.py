"""Place the committed evaluation data where the evaluation scripts expect it (backend/.eval-cache/).

    python3 scripts/setup_eval_data.py            # from the LLMfinal folder; verifies every SHA-256 first

The evaluation scripts in scripts/ (eval_retrieval_benchmark.py, rag_research_eval.py, rag_v2/*) read the corpus and the
validation set from backend/.eval-cache/, a git-ignored folder. The data itself is committed under data/processed/ and
research/data/benchmarks/. This script copies it there with the file names the scripts use. The research scripts
(research/scripts/) read data/processed/ directly and do not need this step.
"""
from __future__ import annotations

import hashlib
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / "backend" / ".eval-cache"

# (source file, name in backend/.eval-cache, expected sha256 prefix, used by)
FILES = [
    ("data/processed/corpus_rag_2026-11-26_27docs.json", "public_corpus.json", "7bb1a20f19fd28bc",
     "rag_research_eval.py, rag_v2/* (27 documents, 749 chunks)"),
    ("data/processed/corpus_milestone1-2_2026-11-23_22docs.json", "public_corpus_snapshot1.json", "0c3806b109177475",
     "retrieval_pilot_v0.1_milestone1/2 results"),
    ("data/processed/corpus_v2_2026-11-23_24docs.json", "public_corpus_v2.json", "da5caf39ff512c73",
     "research corpus_v2"),
    ("research/data/benchmarks/retrieval_heldout_v0.2.json", "heldout_v0.2.json", "a273350180dc1167",
     "validation set retrieval-heldout-0.2 (100 questions)"),
]


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> int:
    CACHE.mkdir(parents=True, exist_ok=True)
    ok = True
    for src, name, prefix, used in FILES:
        path = ROOT / src
        if not path.exists():
            print(f"MISSING  {src}")
            ok = False
            continue
        digest = sha256(path)
        if not digest.startswith(prefix):
            print(f"CHECKSUM {src}: {digest[:16]} != expected {prefix}")
            ok = False
            continue
        shutil.copyfile(path, CACHE / name)
        print(f"ok       {src} -> backend/.eval-cache/{name}  ({used})")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
