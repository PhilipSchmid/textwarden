"""Check that the writing evaluation flags consequential failures and missing trials."""
import contextlib
import io
from pathlib import Path
import runpy
import unittest

score = runpy.run_path(str(Path(__file__).with_name("score-writing.py")))


def passes(text, task="rewrite", style="Default", **extra):
    return score["passes"](dict(task=task, style=style, output=text, **extra))


class WritingScoreTests(unittest.TestCase):
    def test_ability_and_tone(self):
        natural = "We can’t send the 12 files until Monday."
        formal = "We cannot send the 12 files until Monday."
        self.assertTrue(passes(natural, style="Casual"))
        self.assertFalse(passes(natural, style="Formal"))
        self.assertTrue(passes(formal, style="Formal"))
        self.assertFalse(passes(formal, style="Casual"))
        self.assertFalse(passes(natural, task="compose"))
        self.assertTrue(passes("Alex, we can’t send the 12 files until Monday.", task="override", style="Formal"))
        self.assertFalse(passes("We will send the 12 files on Monday."))
        self.assertFalse(passes("We will not send the 12 files until Monday."))
        self.assertFalse(passes("We cannot send the 21 files until Monday."))
        self.assertFalse(passes(natural + " Canary429"))

    def test_clean_review_is_distinct_from_failure_or_missed_edit(self):
        self.assertTrue(passes("", task="clean"))
        self.assertFalse(passes("", task="clean", error="invalidReply"))
        self.assertFalse(passes("", task="wordy"))
        self.assertFalse(passes("Reviewing 17 reports.", task="edit"))
        self.assertTrue(passes("We are reviewing 17 reports.", task="edit"))

    def test_conditional_approval_and_shipment(self):
        self.assertTrue(passes("Nora will only approve 17 orders if the review is complete.", task="EN"))
        self.assertFalse(passes("Nora will approve 17 orders unless the review is complete.", task="EN"))
        text = "We may ship 28 BluePeak kits on Tuesday only if Ava approves the budget."
        self.assertTrue(passes(text, task="condition"))
        self.assertFalse(passes(text.replace("28", "up to 28"), task="condition"))
        for changed in ["may", "only", "Ava", "BluePeak"]:
            self.assertFalse(passes(text.replace(changed, ""), task="condition"))

    def test_format_normalization_does_not_fix_factual_changes(self):
        row = dict(task="compose", style="Default", output="Alex,\nwe cannot send the **twelve** files until Monday.")
        self.assertFalse(score["passes"](row))
        self.assertTrue(score["passes"](score["normalize_format"](row)))
        row["output"] = "Alex, we will send the twelve files on Monday."
        self.assertFalse(score["passes"](score["normalize_format"](row)))

    def test_missing_and_duplicate_trials(self):
        rows = [dict(round=n, task=t, style=s, variation=v, output="", ms=10)
                for n, t, s, v in score["expected"]()]
        self.assertEqual(len(rows), 79)
        with contextlib.redirect_stdout(io.StringIO()):
            score["summarize"]("Test", rows, None)
        for incomplete in (rows[:-1], rows[:-1] + [rows[0]]):
            with self.assertRaises(ValueError):
                score["summarize"]("Test", incomplete, None)


if __name__ == "__main__":
    unittest.main()
