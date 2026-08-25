"""Story retrieval for grounding generation in the corpus.

Reimplements the search in `src/rag.py`'s `StoryGenerator`, keeping its
algorithm and its Arabic handling while fixing three things the audit flagged:

- **A hardcoded Windows path.** `chromadb.PersistentClient(path="datasets\\\\chroma_db")`
  does not resolve on the Linux or macOS host this deploys to.
- **Per-instance lazy loading.** The embedding model and cross-encoder loaded on
  first use *inside a request*, so the first story generation after a restart
  paid a multi-hundred-megabyte download while a child waited.
- **Construction coupled to the LLM.** `StoryGenerator.__init__` builds a
  `ChatGroq` client, so retrieval could not be used without one. Phase 7
  requires model calls to go through `ai_service`, so the two are separated.

The tiering is the original's own: `StoryGenerator.search` takes a `search_type`
from 1 to 5 selecting vector, BM25, both, vector+rerank, or all three. That is
preserved, with BM25 as the default — it is pure Python and needs no downloads,
so the service is useful immediately, and the heavier tiers are opt-in.
"""

from __future__ import annotations

import logging
import pathlib
from dataclasses import dataclass
from enum import IntEnum
from typing import Any

from app.prompts.reading import BM25_STOP_WORDS
from app.verification.arabic import normalize

logger = logging.getLogger(__name__)

CORPUS_FILENAME = "Formatted-MSA-prompts-stories-for-fine-tuning.csv"
CHROMA_DIRNAME = "chroma_db"

EMBEDDING_MODEL = "Omartificial-Intelligence-Space/Arabic-Triplet-Matryoshka-V2"
RERANKER_MODEL = "BAAI/bge-reranker-base"
COLLECTION_NAME = "stories"


class SearchMode(IntEnum):
    """Mirrors `StoryGenerator.search`'s `search_type` argument."""

    VECTOR = 1
    BM25 = 2
    HYBRID = 3
    VECTOR_RERANKED = 4
    FULL = 5

    @property
    def needs_embeddings(self) -> bool:
        return self in {SearchMode.VECTOR, SearchMode.HYBRID,
                        SearchMode.VECTOR_RERANKED, SearchMode.FULL}

    @property
    def needs_reranker(self) -> bool:
        return self in {SearchMode.VECTOR_RERANKED, SearchMode.FULL}


@dataclass(frozen=True, slots=True)
class RetrievedStory:
    text: str
    score: float


def tokenize_for_bm25(text: str) -> list[str]:
    """Normalises and tokenises for BM25.

    Uses the app's shared `normalize` (which folds hamza, tā' marbūṭa, and alif
    maqṣūra) rather than a second private copy — `StoryGenerator._normalize_arabic`
    performs the same folds, so the two agree.

    Folding is right *here* even though it is wrong when comparing corrections:
    matching a query to a document should ignore spelling variation, while
    grading a spelling correction must not.
    """
    return [token for token in normalize(text).split() if token]


# The stop-word list is normalised at import, which fixes a bug carried over
# from the original.
#
# `StoryGenerator._preprocess_query` normalises the query *first* — folding
# على → علي and إلى → الي — and then filters against a set holding the
# unnormalised spellings. Four of the twenty-four entries (على، إلى، إذا، إليه)
# therefore never matched anything, and passed straight through into the BM25
# query. They are among the most common words in Arabic, so every search was
# scored partly on them.
#
# Folding both sides makes the whole list effective.
_NORMALISED_STOP_WORDS = frozenset(normalize(word) for word in BM25_STOP_WORDS)


def strip_stop_words(tokens: list[str]) -> list[str]:
    """Drops Arabic function words.

    Takes already-normalised tokens, and compares against the normalised list —
    see the note above.
    """
    return [token for token in tokens if token not in _NORMALISED_STOP_WORDS]


class StoryRetriever:
    """Retrieves reference stories to ground generation.

    Loaded once at startup. Everything heavy is behind `mode`, so the default
    configuration starts instantly.
    """

    def __init__(
        self,
        *,
        corpus_path: pathlib.Path | None = None,
        chroma_dir: pathlib.Path | None = None,
        mode: SearchMode = SearchMode.BM25,
    ) -> None:
        datasets = _datasets_dir()
        self._corpus_path = corpus_path or datasets / CORPUS_FILENAME
        self._chroma_dir = chroma_dir or datasets / CHROMA_DIRNAME
        self.mode = mode

        self._stories: list[str] = []
        self._common_words: frozenset[str] = frozenset()
        self._bm25: Any = None
        self._collection: Any = None
        self._reranker: Any = None

    @property
    def is_ready(self) -> bool:
        return self._bm25 is not None

    @property
    def story_count(self) -> int:
        return len(self._stories)

    # -- Loading -------------------------------------------------------------

    def load(self) -> None:
        """Builds every index the configured mode needs. Blocking."""
        if self.is_ready:
            return

        self._load_corpus()
        self._build_bm25()
        self._build_common_words()

        if self.mode.needs_embeddings:
            self._open_collection()
        if self.mode.needs_reranker:
            self._load_reranker()

        logger.info(
            "story retriever ready (%s stories, mode %s)",
            len(self._stories), self.mode.name,
        )

    def _load_corpus(self) -> None:
        """Reads the story column out of the corpus.

        Uses the standard library rather than pandas. The original notebook code
        used `pd.read_csv`, which is natural in a notebook and a 50 MB
        dependency here for the sake of selecting one column — and pandas sits
        in the ML extras, so the *default* retrieval mode could not start in an
        image built without them. `csv` handles the quoted, newline-containing
        story fields correctly and reads the same 996 rows.
        """
        import csv

        if not self._corpus_path.exists():
            raise FileNotFoundError(f"story corpus not found: {self._corpus_path}")

        # The field can hold a full story, which exceeds the default limit on
        # some platforms.
        csv.field_size_limit(10_000_000)

        with open(self._corpus_path, encoding="utf-8-sig", newline="") as handle:
            self._stories = [
                story
                for row in csv.DictReader(handle)
                if (story := (row.get("Story") or "").strip())
            ]

        if not self._stories:
            raise ValueError("story corpus is empty")

    def _build_common_words(self, *, document_fraction: float = 0.05) -> None:
        """Words common enough that glossing them is noise.

        A live beginner passage came back with fourteen glossary entries for six
        sentences, including الأرض, سمع, and صديقه. The prompt already says
        "لا تختر الكلمات العربية البسيطة والشائعة جدًا", and the model ignored
        it — instruction is not enforcement.

        Rather than guess at a word list, this measures against the corpus the
        project already ships. The 5% threshold is set from the data, not
        picked: measured document frequencies for that live glossary were

            الأرض 12.2%   صديقه 12.0%   السعادة 12.9%   سمع 7.9%
            الفيل  0.9%   صوته   0.9%   يزرع    0.9%   تفاحة 0.1%

        so 5% separates the words a child meets constantly from the ones worth
        explaining. It marks about 550 of the corpus's 38,794 distinct words.

        A frequency heuristic is not a difficulty measure — a rare word can be
        easy and a common one hard — but it is measured rather than assumed, and
        it removes the failure that was actually observed.
        """
        from collections import Counter

        threshold = max(1, int(len(self._stories) * document_fraction))
        document_frequency: Counter[str] = Counter()

        for story in self._stories:
            document_frequency.update(set(tokenize_for_bm25(story)))

        self._common_words = frozenset(
            word for word, count in document_frequency.items() if count >= threshold
        )
        logger.info(
            "glossary filter: %s words appear in >=%s%% of the corpus",
            len(self._common_words), int(document_fraction * 100),
        )

    def is_common_word(self, word: str) -> bool:
        """True when the word is too frequent in the corpus to be worth glossing."""
        tokens = tokenize_for_bm25(word)
        return bool(tokens) and all(token in self._common_words for token in tokens)

    def _build_bm25(self) -> None:
        from rank_bm25 import BM25Okapi

        self._bm25 = BM25Okapi([tokenize_for_bm25(s) for s in self._stories])

    def _open_collection(self) -> None:
        """Opens the prebuilt Chroma index.

        The index is committed (24 MB, 996 embeddings at 768 dims) so it is not
        rebuilt on every deploy — re-embedding the corpus would take minutes and
        produce the same vectors.
        """
        try:
            import chromadb
            from chromadb.utils import embedding_functions

            client = chromadb.PersistentClient(path=str(self._chroma_dir))
            self._collection = client.get_or_create_collection(
                name=COLLECTION_NAME,
                embedding_function=(
                    embedding_functions.SentenceTransformerEmbeddingFunction(
                        model_name=EMBEDDING_MODEL
                    )
                ),
            )
            logger.info("chroma collection open (%s docs)", self._collection.count())
        except Exception:
            # Vector search is an enhancement over BM25, not a requirement.
            # Losing it should degrade quality, not take the feature down.
            logger.exception("vector search unavailable; continuing with BM25")
            self._collection = None

    def _load_reranker(self) -> None:
        try:
            from sentence_transformers import CrossEncoder

            self._reranker = CrossEncoder(RERANKER_MODEL)
        except Exception:
            logger.exception("reranker unavailable; continuing without it")
            self._reranker = None

    # -- Search --------------------------------------------------------------

    def search(self, query: str, *, limit: int = 5) -> list[RetrievedStory]:
        """Returns reference stories for a topic query.

        Follows the original's tiering, degrading to whatever is loaded rather
        than failing when an optional component is missing.
        """
        if not self.is_ready:
            return []

        candidates: list[str] = []

        if self.mode.needs_embeddings and self._collection is not None:
            candidates.extend(self._vector_search(query, limit))

        if self.mode in {SearchMode.BM25, SearchMode.HYBRID, SearchMode.FULL} or not candidates:
            candidates.extend(self._bm25_search(query, limit))

        # Preserves first-seen order, as the original's dict.fromkeys does.
        unique = list(dict.fromkeys(candidates))

        if self.mode.needs_reranker and self._reranker is not None and unique:
            unique = self._rerank(query, unique)

        return [RetrievedStory(text=text, score=0.0) for text in unique[:limit]]

    def _bm25_search(self, query: str, limit: int) -> list[str]:
        tokens = strip_stop_words(tokenize_for_bm25(query))
        if not tokens:
            return []

        scores = self._bm25.get_scores(tokens)
        ranked = sorted(range(len(scores)), key=lambda i: scores[i], reverse=True)
        return [self._stories[i] for i in ranked[:limit]]

    def _vector_search(self, query: str, limit: int) -> list[str]:
        try:
            result = self._collection.query(
                query_texts=[query], n_results=limit, include=["documents"]
            )
            return list(result["documents"][0])
        except Exception:
            logger.warning("vector search failed; falling back to BM25", exc_info=True)
            return []

    def _rerank(self, query: str, documents: list[str]) -> list[str]:
        try:
            scores = self._reranker.predict([(query, doc) for doc in documents])
            ordered = sorted(zip(documents, scores), key=lambda pair: pair[1], reverse=True)
            return [doc for doc, _ in ordered]
        except Exception:
            logger.warning("reranking failed; keeping original order", exc_info=True)
            return documents

    def build_context(self, stories: list[RetrievedStory], *, max_chars: int = 6000) -> str:
        """Formats retrieved stories for the prompt.

        Truncated because the corpus median is about 1,500 characters — five of
        those is 7,500 characters of context for a prompt whose output is a
        ten-sentence children's story. The cap keeps the request affordable
        without starving the model of style examples.
        """
        parts: list[str] = []
        used = 0
        for index, story in enumerate(stories, start=1):
            block = f"القصة {index}:\n{story.text}"
            if used + len(block) > max_chars:
                break
            parts.append(block)
            used += len(block)
        return "\n\n".join(parts)


def _datasets_dir() -> pathlib.Path:
    """Where the corpus lives, from settings.

    Imported lazily so this module stays usable in isolation — the tests
    construct a retriever with explicit paths and never touch configuration.
    """
    from app.core.config import get_settings

    return get_settings().resolved_datasets_dir
