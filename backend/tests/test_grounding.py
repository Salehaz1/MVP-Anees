"""Grounding checks.

Safety asks "could this harm a child?". Grounding asks "is this true of what the
child wrote?". For a teaching app the second matters just as much — a corrector
that invents an error teaches a child to distrust it, and one that "corrects" a
word they spelled right teaches them the wrong spelling.
"""

from __future__ import annotations

from app.verification import (
    verify_question,
    verify_story_vocabulary,
    verify_writing_errors,
)
from app.verification.arabic import light_normalize, normalize, tokens


# ---------------------------------------------------------------------------
# Normalisation
# ---------------------------------------------------------------------------


def test_normalize_folds_orthographic_variants_for_matching():
    assert normalize("إلى") == normalize("الى")
    assert normalize("المدرسة") == normalize("المدرسه")
    assert normalize("مُحَمَّد") == normalize("محمد")


def test_light_normalize_preserves_the_distinctions_the_app_teaches():
    """The critical separation.

    Anees exists to teach hamza placement and tā' marbūṭa. Comparing
    corrections through the folding `normalize` reports "الى" → "إلى" as no
    change, which would discard the app's single most common correction.
    """
    assert light_normalize("إلى") != light_normalize("الى")
    assert light_normalize("المدرسة") != light_normalize("المدرسه")
    # Diacritics are still stripped — they are not what is being corrected.
    assert light_normalize("مُحَمَّد") == light_normalize("محمد")


def test_tokens_splits_on_arabic_punctuation():
    assert tokens("ذهب محمد، ثم عاد؟") == ["ذهب", "محمد", "ثم", "عاد"]


# ---------------------------------------------------------------------------
# Writing corrections
# ---------------------------------------------------------------------------

SENTENCE = "ذهب محمد الى المدرسه"


def test_genuine_corrections_are_kept():
    verdict = verify_writing_errors(SENTENCE, [
        {"wrong": "الى", "correct": "إلى", "explanation": "همزة"},
        {"wrong": "المدرسه", "correct": "المدرسة", "explanation": "تاء مربوطة"},
    ])
    assert verdict.ok
    assert len(verdict.kept) == 2


def test_a_correction_for_a_word_the_child_never_wrote_is_dropped():
    """The hallucination this whole module exists for. A child told they
    misspelled a word they never typed learns the tool is wrong."""
    verdict = verify_writing_errors(SENTENCE, [
        {"wrong": "الى", "correct": "إلى"},
        {"wrong": "الحديقة", "correct": "الحديقه"},
    ])
    assert not verdict.ok
    assert [e["wrong"] for e in verdict.kept] == ["الى"]
    assert "not_in_source" in verdict.reasons


def test_a_correction_that_changes_nothing_is_dropped():
    verdict = verify_writing_errors(SENTENCE, [
        {"wrong": "محمد", "correct": "محمد"},
    ])
    assert verdict.kept == []
    assert "no_change" in verdict.reasons


def test_the_definite_article_does_not_break_matching():
    """A corrector legitimately reports "المدرسة" where the child wrote
    "مدرسه". Rejecting that would discard a real correction."""
    verdict = verify_writing_errors("ذهبت الى مدرسه جميله", [
        {"wrong": "المدرسه", "correct": "المدرسة"},
    ])
    assert len(verdict.kept) == 1


def test_partial_hallucination_keeps_the_good_corrections():
    """Discarding the whole response would throw away three real corrections to
    remove one invented item."""
    verdict = verify_writing_errors("ذهب محمد الى المدرسه وقرا كتابا", [
        {"wrong": "الى", "correct": "إلى"},
        {"wrong": "المدرسه", "correct": "المدرسة"},
        {"wrong": "قرا", "correct": "قرأ"},
        {"wrong": "الملعب", "correct": "الملعبب"},
    ])
    assert len(verdict.kept) == 3
    assert len(verdict.dropped) == 1


def test_incomplete_corrections_are_dropped():
    verdict = verify_writing_errors(SENTENCE, [
        {"wrong": "", "correct": "إلى"},
        {"wrong": "الى", "correct": ""},
        {"wrong": "الى", "correct": "إلى"},
    ])
    assert len(verdict.kept) == 1
    assert verdict.reasons.count("incomplete") == 2


def test_the_spell_checker_field_names_are_supported():
    """`src/spell_checker.py` returns wrong/correct; the published API uses
    word/correction. Both must work so neither side has to be rewritten."""
    verdict = verify_writing_errors(
        SENTENCE,
        [{"word": "الى", "correction": "إلى"}],
        wrong_key="word",
        correct_key="correction",
    )
    assert len(verdict.kept) == 1


# ---------------------------------------------------------------------------
# Questions
# ---------------------------------------------------------------------------


def test_a_well_formed_question_passes():
    assert verify_question("ما معنى كلمة شجاع؟", "قوي القلب",
                           ["خائف", "حزين", "غاضب"]).ok


def test_a_question_containing_its_own_answer_is_rejected():
    verdict = verify_question("ما معنى قوي القلب؟", "قوي القلب",
                              ["خائف", "حزين", "غاضب"])
    assert "question_leaks_answer" in verdict.reasons


def test_the_answer_appearing_among_the_distractors_is_rejected():
    """Two correct options means the child is marked wrong for being right."""
    verdict = verify_question("ما معنى شجاع؟", "قوي القلب",
                              ["خائف", "قوي القلب", "غاضب"])
    assert "answer_duplicated_in_distractors" in verdict.reasons


def test_duplicate_distractors_are_rejected():
    """Quietly turns a four-option question into a three-option one."""
    verdict = verify_question("ما معنى شجاع؟", "قوي القلب",
                              ["خائف", "خائف", "غاضب"])
    assert "duplicate_distractors" in verdict.reasons


def test_the_wrong_number_of_distractors_is_rejected():
    """The UI lays out exactly four options."""
    assert "wrong_distractor_count" in verify_question(
        "ما معنى شجاع؟", "قوي القلب", ["خائف", "حزين"]
    ).reasons


# ---------------------------------------------------------------------------
# Story vocabulary
# ---------------------------------------------------------------------------

STORY = "كان الأرنب الصغير يحب الصدق، فذهب إلى الغابة ليساعد أصدقاءه"


def test_vocabulary_for_words_in_the_story_is_kept():
    verdict = verify_story_vocabulary(STORY, [
        {"word": "الصدق", "meaning": "قول الحقيقة"},
        {"word": "الغابة", "meaning": "مكان فيه أشجار كثيرة"},
    ])
    assert verdict.ok
    assert len(verdict.kept) == 2


def test_glossary_entries_for_absent_words_are_dropped():
    """A child looking up a word and not finding it in the story learns the
    glossary is unreliable."""
    verdict = verify_story_vocabulary(STORY, [
        {"word": "الصدق", "meaning": "قول الحقيقة"},
        {"word": "البحر", "meaning": "ماء كثير"},
    ])
    assert [item["word"] for item in verdict.kept] == ["الصدق"]
    assert len(verdict.dropped) == 1


# ---------------------------------------------------------------------------
# Arabic clitics
# ---------------------------------------------------------------------------


def test_attached_prefixes_do_not_break_matching():
    """Arabic writes conjunctions and prepositions as attached prefixes. A
    child writing "وقرا" and a corrector reporting "قرا" mean the same word;
    treating them as different discarded every such correction."""
    verdict = verify_writing_errors("ذهب محمد الى المدرسه وقرا كتابا", [
        {"wrong": "قرا", "correct": "قرأ", "explanation": "همزة على الألف"},
    ])
    assert len(verdict.kept) == 1, verdict.reasons


def test_stacked_prefixes_are_handled():
    """"وبالمدرسة" carries و + ب + ال before the stem."""
    from app.verification.arabic import clitic_variants, normalize

    variants = clitic_variants(normalize("وبالمدرسة"))
    assert "مدرسه" in variants


def test_short_words_are_not_mangled_by_prefix_stripping():
    """"ولد" (boy) must not be reduced to "لد"."""
    from app.verification.arabic import clitic_variants

    assert clitic_variants("ولد") == {"ولد"}


def test_clitic_matching_does_not_make_grounding_useless():
    """The relaxation must not accept an entirely unrelated word."""
    verdict = verify_writing_errors("ذهب محمد الى المدرسه", [
        {"wrong": "الطائرة", "correct": "الطائره"},
    ])
    assert verdict.kept == []
    assert "not_in_source" in verdict.reasons
