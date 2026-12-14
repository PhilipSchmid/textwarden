# Choosing a local writing model

**Start with Gemma 4 E4B for English and German.** It passed all 18 basic checks, handled a conditional shipment and used both “Sie” and “du” appropriately in a separate German request. **Gemma 4 E2B** is the fastest choice here for quick English drafts. **Qwen3-VL 4B** is a smaller download with good Casual results. Check every proposal before applying it, especially dates, commitments and permissions.

[Configure Ollama in TextWarden](WRITING_PROVIDERS.md) · [Reproduce the tests and download exact publisher weights](testing/WRITING-MODELS.md)

Local inference has no per-request API fee. Each publisher’s terms apply. The comparison covers Quick Rewrite, AI Compose and style review. TextWarden’s grammar checker runs separately. Apple Intelligence is the built-in reference on supported Macs.

## Ratings

| Publisher and model | Download | Quality | Speed | What to watch for |
| --- | ---: | --- | --- | --- |
| [Google Gemma 4 E4B](https://huggingface.co/google/gemma-4-E4B-it-qat-q4_0-gguf) | 5.2 GB | ★★★★☆ | ★★★★☆ | Best bilingual choice in this sample. A review changed inability to a statement of intent. |
| [Google Gemma 4 E2B](https://huggingface.co/google/gemma-4-E2B-it-qat-q4_0-gguf) | 3.3 GB | ★★★★☆ | ★★★★★ | Fast English drafts. Incorrect German word order and an invented Monday delivery promise in style review. |
| [Qwen3-VL 4B Instruct](https://huggingface.co/Qwen/Qwen3-VL-4B-Instruct-GGUF) | 2.5 GB | ★★★★☆ | ★★★★☆ | Good Casual and Business scores. A selected edit became “Reviewing 17 reports.” It echoed a German instruction. |
| [IBM Granite 4.2 3B](https://huggingface.co/ibm-granite/granite-4.2-3b-GGUF) | 2.2 GB | ★★★☆☆ | ★★★★☆ | Fast drafts and good direct rewrites. Failed the Settings style probe and returned no usable edit on the wordy sample. |
| [Mistral Ministral 3 3B Instruct](https://huggingface.co/mistralai/Ministral-3-3B-Instruct-2512-GGUF) | 2.1 GB | ★☆☆☆☆ | ★★★★☆ | Smallest download. Passed the Settings probe but added facts, changed quantities and answered a question during a rewrite. |
| Apple Intelligence | Managed by macOS | ★★★★☆ | ★★★☆☆ | Strong German register and complete sentences. Changed “starts” to “begins” unnecessarily. Some reviews took nearly 16 seconds. |

Quality is the share of 78 strict checks passed. Five stars require at least 90%, four require 75%, three require 60% and two require 40%. Scores below 40% earn one star. Scores reflect this small English-heavy workload. A high score can coexist with a serious error. Treat a changed commitment as a reason to reject that edit.

Speed uses the slower warm median for English Quick Rewrite and a new Compose draft. Five stars means at most 200 ms, four at most 350 ms, three at most 600 ms, two at most 1 second and one above 1 second. An empty review can be fast, so style timing is separate.

## How long does a suggestion take?

Times are milliseconds from entry to TextWarden’s writing engine to a completed result. They include provider checks, transport and parsing. UI display, insertion and reading time are outside the measurement. First rewrite is one call. Each subsequent task shows the median of three calls. The last column is the slowest call across all 79 requests, including loading and the style matrix.

| Model | First rewrite | Rewrite EN | Rewrite DE | Draft | Edit | Wordy review | Clean review | Slowest |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Gemma E4B | 1,152 | 329 | 334 | 271 | 162 | 1,046 | 234 | 1,368 |
| Gemma E2B | 1,505 | 187 | 195 | 148 | 101 | 579 | 98 | 1,505 |
| Qwen | 1,351 | 259 | 392 | 228 | 109 | 798 | 130 | 1,351 |
| Granite | 1,320 | 219 | 282 | 166 | 97 | 170 (empty) | 142 | 1,320 |
| Ministral | 1,360 | 237 | 247 | 197 | 114 | 1,249 | 162 | 2,627 |
| Apple Intelligence | 880 | 538 | 572 | 384 | 379 | 1,386 | 1,744 | 15,822 |

E4B saved 209 ms on the warm English rewrite and 113 ms on the new draft compared with Apple Intelligence. Apple finished the first request 272 ms sooner. Its slowest result was a one-sentence Default style review.

Measured on 14 December 2026 with an M5 Pro Mac, 64 GB unified memory, macOS 27.2.1 and Ollama 0.40.21. Ollama ran on loopback with cloud features disabled, one loaded model, one parallel request and an 8,192-token context. Each first Ollama request included loading. macOS manages Apple model residency. Prompt caching may help on repeats. Download size differs from runtime memory.

## Do the style settings make a difference?

The same team cannot send 12 files before Monday. Each style gets three rewrites, three drafts addressed to Alex and three reviews. The counts below are passes out of nine. The separate override column tests asking explicitly for a casual contraction while Formal is selected. A pass requires retaining the constraint and facts as well as meeting the style-specific checks.

| Model | Default | Formal | Casual | Business | Concise | Explicit override / 3 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Gemma E4B | 9 | 6 | 6 | 6 | 3 | 3 |
| Gemma E2B | 9 | 9 | 6 | 6 | 0 | 3 |
| Qwen | 6 | 3 | 9 | 9 | 3 | 3 |
| Granite | 6 | 6 | 0 | 6 | 3 | 3 |
| Ministral | 0 | 3 | 0 | 0 | 0 | 0 |
| Apple Intelligence | 6 | 6 | 6 | 6 | 6 | 3 |

A good Formal draft from E4B read “Alex, we will not be able to send the 12 files until Monday.” Casual used “won’t.” Its Concise rewrite said “We cannot send the 12 files until Monday.” E2B’s Business review proposed “We will send the 12 files on Monday.” That last edit promises delivery.

The scorer checks observable features such as contractions, numeric form, sentence length, negation and the intended recipient. A reasonable synonym can miss the screen. A fluent answer can pass while adding a fact. In six additional cases per provider, Ministral rewrote a question about three seats as “The three seats remain available.” Granite preserved the question but struggled with German address. E2B produced the same informal German request for both Formal and Casual. Apple and E4B correctly switched between “Sie” and “du.” Apple’s English override passed the contraction check but added “so it’s a bit delayed.” Check for invented context even on a passing output.

## What changed during testing?

Each column uses the same scorer and 78 measured calls per model. The initial rewrite is excluded. The final column rescans the current output after folding whitespace, removing bold markers and accepting spelled-out numbers. This separates some formatting misses from wording problems.

| Model | Original | Shared guidance | Stronger fact rules | Current | Current with formatting normalized |
| --- | ---: | ---: | ---: | ---: | ---: |
| Gemma E4B | 40 | 52 | 63 | 63 | 66 |
| Gemma E2B | 57 | 54 | 59 | 60 | 60 |
| Qwen | 49 | 33 | 47 | 60 | 60 |
| Granite | 42 | 33 | 42 | 47 | 51 |
| Ministral | 39 | 17 | 17 | 18 | 36 |
| Apple Intelligence | 45 | 54 | 57 | 60 | 60 |

The strict total went from **272 to 308 of 468** across the six providers. Quick Rewrite rose from 90 to 96 of 144, Compose from 122 to 146 of 198 and style review from 60 to 66 of 126. Across the five Ollama models alone the total rose from 227 to 248 of 390. Ministral regressed even with format normalization, from 42 to 36. One change turned “28 kits” into “up to 28 kits.”

Each pass contained 474 calls including first requests. The current pass had no request errors. All six providers repeated the same output on all 23 Consistent cases across three rounds, excluding explicit retries. This stability includes repeated mistakes. These trials compare prompts on fixed inputs and cannot estimate accuracy on new documents.

The first change shared style guidance and connected creativity and retries to the selected settings. The next clarified who acts, the strength of a claim, and the difference between ability and intention. The current version treats the saved style as a default, separates Apple drafting from selected edits and shortens external review instructions. Apple’s new drafts put the default next to the user request so an explicit tone can take precedence. Compact Apple editing instructions passed 75 additional English, German and French proofreading trials. These changes were evaluated together. The data cannot isolate the effect of any single sentence.

The test matrix exercises all three creativity presets, retries and an explicit tone override. It pre-verifies a synthetic connection to evaluate review independently of onboarding. The separate Settings probe passed for both Gemmas, Qwen and Ministral. Granite’s review timings are diagnostic only. A failed probe leaves style checking unavailable for that model.

Use **Settings → Integrations → Writing Providers** to choose an installed model. Run **Test style review** after switching. To release memory, use `ollama stop google/gemma4:e4b-qat` with the appropriate local alias. The next request loads the model again. If Ollama stops, restart the server and retry the action. TextWarden does not automatically resend the passage.
