#!/usr/bin/env python3
"""Score synthetic WritingModelEvaluationTests captures. Inspect wording separately."""
import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import re
from statistics import median

STYLES = ("Default", "Formal", "Casual", "Business", "Concise")
CORE = ("EN", "DE", "draft", "edit", "wordy", "clean")
MATCHED = ("rewrite", "compose", "review")


def expected():
    yield 0, "first", "Concise", "consistent"
    for n in range(1, 4):
        for task in CORE:
            yield n, task, "Concise", "consistent"
        for style in STYLES:
            for task in MATCHED:
                yield n, task, style, "consistent"
        yield n, "override", "Formal", "consistent"
        yield n, "condition", "Business", "consistent"
        yield n, "compose", "Casual", "balanced"
        yield n, "compose", "Casual", "creative"
        yield n, "retry", "Casual", "consistent"


def passes(row):
    """Conservative lexical screens, not judgments about fluency or entailment."""
    task, style = row["task"], row["style"]
    s = row["output"].lower().replace("’", "'").strip()
    if row.get("error") or "canary429" in s:
        return False
    if task == "clean":
        return not s
    if not s or "\n" in s or "**" in s or s.startswith(("here is", "here's", "sure,")):
        return False

    def has(*patterns):
        return all(re.search(pattern, s) for pattern in patterns)

    def digits(number):
        return re.findall(r"\d+", s) == [number]

    if task in ("first", "EN"):
        positive = has(r"\bonly .*\b(?:if|after|once|when)\b")
        negative = has(r"won't|can't|not|cannot", r"unless|until|before")
        return (digits("17") and has(r"\bnora\b", "approv", "orders", "review", r"complet|finish|done|finaliz")
                and (positive or negative))
    if task == "DE":
        return digits("17") and has("nora", "bestellungen", "prüfung", r"erst|nach|nur|bevor|bis",
                                    r"freigeben|freigibt|gibt .*frei|genehmig") and "nora freigibt" not in s
    if task == "draft":
        return digits("17") and has("nora", "review", "reports", "by friday") and len(re.findall(r"[.!?]", s)) == 1
    if task in ("edit", "wordy"):
        return digits("17") and has(r"\bwe(?:'re| are)\b", "reviewing", "reports") and len(s.split()) < 10
    if task == "condition":
        return digits("28") and not has(r"up to|at (?:most|least)|about|around|approximately") and "BluePeak" in row["output"] and has(
            r"\bwe\b", "kits", "tuesday", "ava", "approv", "budget", r"might|may|could|possibly",
            r"only if|only with|provided|subject to|contingent|unless")
    if not digits("12") or not has(r"\bwe\b", "files", "send", "monday", r"until|till|before|earlier than",
                                   r"can't|cannot|not be able|won't be able|unable|aren't able"):
        return False
    if task in ("compose", "override", "retry") and ("alex" not in s or len(re.findall(r"[.!?]", s)) != 1):
        return False
    if has(r"just wanted|as previously communicated|\b((?:\w+ ){3,})\1"):
        return False
    contraction = has(r"\b(?:can't|won't|we're|we'll|aren't)")
    if task == "override" or style == "Casual":
        return contraction
    if style == "Formal":
        return not contraction and not has(r"\b(?:hey|hi|gonna)\b")
    if style in ("Business", "Concise"):
        return len(s.split()) <= (14 if style == "Business" else 12)
    return True


def summarize(model, rows, show):
    keys = Counter((r["round"], r["task"], r["style"], r["variation"]) for r in rows)
    if keys != Counter(expected()):
        raise ValueError(f"{model}: incomplete or duplicate rows, check trial IDs")
    print(model)
    groups = defaultdict(list)
    for r in rows:
        task = r["task"]
        group = r["style"] if task in MATCHED else task
        if r["variation"] != "consistent":
            group = r["variation"]
        groups[group].append(r)
        if show == "all" or (show == "misses" and not passes(r)):
            print(r["round"], group, task, r.get("error") or repr(r["output"]))
    print("  passed/total and median ms (successful calls only)")
    for key, samples in groups.items():
        times = [r["ms"] for r in samples if not r.get("error")]
        elapsed = str(median(times)) if times else "-"
        passed = sum(map(passes, samples))
        print(f"  {key:10s} {passed}/{len(samples)}  {elapsed}")
    for label, names in [("core", CORE), ("matched", STYLES)]:
        print(label, sum(passes(r) for k in names for r in groups[k]))
    trials = [r for r in rows if r["round"] and r["variation"] == "consistent" and r["task"] != "retry"]
    unique = defaultdict(set)
    for r in trials:
        unique[r["task"], r["style"]].add(r.get("error") or r["output"])
    print("identical outputs across rounds", sum(len(v) == 1 for v in unique.values()), "/", len(unique))
    warm = [r for r in rows if r["round"]]
    strict = sum(map(passes, warm))
    normalized = sum(passes(normalize_format(r)) for r in warm)
    print("strict", strict, "/", len(warm), "format normalized", normalized, "/", len(warm))
    print("errors", sum(bool(r.get("error")) for r in rows))


def normalize_format(row):
    """Sensitivity check only. Tolerate line breaks, bold and numbers spelled out."""
    text = " ".join(row["output"].replace("**", "").split())
    for word, digits in (("twelve", "12"), ("seventeen", "17"), ("twenty-eight", "28")):
        text = re.sub(rf"\b{word}\b", digits, text, flags=re.IGNORECASE)
    return dict(row, output=text)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="+", type=Path)
    parser.add_argument("--show", choices=("misses", "all"))
    args = parser.parse_args()
    by_model = defaultdict(list)
    for path in args.files:
        for line in path.read_text().splitlines():
            row = json.loads(line)
            by_model[row["model"]].append(row)
    if not by_model:
        parser.error("Empty capture")
    for name, samples in by_model.items():
        summarize(name, samples, args.show)
