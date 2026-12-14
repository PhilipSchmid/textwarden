# Reproduce the local writing comparison

[Results and recommendations](../WRITING_PROVIDER_MODELS.md) · [Evaluation cases](../../Tests/Unit/WritingModelEvaluationTests.swift) · [Scoring rules](../../Scripts/score-writing.py)

Use synthetic data and a local Ollama server. The opt-in XCTest creates a unique preferences domain for each model and sends requests through TextWarden’s writing engine. Only the literal `Apple` selects Apple Intelligence. Every other name selects Ollama at `127.0.0.1:11434`. The app checks installed model metadata before sending the passage. No hosted API keys are needed.

## Exact weights

Each link points to the publisher’s file at a fixed revision. Download only the models you want to test. The aliases below are local names. The tests used text weights without a vision projector.

| Local alias | Publisher file | SHA-256 |
| --- | --- | --- |
| `google/gemma4:e4b-qat` | [gemma-4-E4B_q4_0-it.gguf](https://huggingface.co/google/gemma-4-E4B-it-qat-q4_0-gguf/blob/4b4a2c1d584be7264f87aac328a1bc739ce81b6c/gemma-4-E4B_q4_0-it.gguf) | `676c35070db6dbe52f93e9c864ee0fba4eddea94b9c875d9cb10daff453fbaee` |
| `google/gemma4:e2b-qat` | [gemma-4-E2B_q4_0-it.gguf](https://huggingface.co/google/gemma-4-E2B-it-qat-q4_0-gguf/blob/675cff42a74c774d6cb76f76d8eacb49b48c9b93/gemma-4-E2B_q4_0-it.gguf) | `fa401b55b07ee70a54c6dae3903c783a6e65064312529ea57175cb5f8dec6634` |
| `qwen/qwen3-vl:4b-instruct` | [Qwen3VL-4B-Instruct-Q4_K_M.gguf](https://huggingface.co/Qwen/Qwen3-VL-4B-Instruct-GGUF/blob/1cd86afb9a95c410a6038ab3b40d8b578c892266/Qwen3VL-4B-Instruct-Q4_K_M.gguf) | `66358cb18bb6b3b1b6675aa412c7a88ef01d228f481184d13668e5201c730a0a` |
| `mistralai/ministral3:3b-instruct` | [Ministral-3-3B-Instruct-2512-Q4_K_M.gguf](https://huggingface.co/mistralai/Ministral-3-3B-Instruct-2512-GGUF/blob/eb599d408350ea2bb60452cb86be7c7b2fc28227/Ministral-3-3B-Instruct-2512-Q4_K_M.gguf) | `9ed150d4367e68df0ac8e1540f6ddc65b42d0ee26378329d1ecbca60f93fc5f8` |
| `ibm-granite/granite4.2:3b` | [granite-4.2-3b-Q4_K_M.gguf](https://huggingface.co/ibm-granite/granite-4.2-3b-GGUF/blob/c40945d71cd90f249a56985e8155551a9188dc30/granite-4.2-3b-Q4_K_M.gguf) | `e0406663965846ae22a403456eb826ccce5f450840491f71952f18a7cb78e7d5` |

On a dedicated test server, start Ollama in one terminal. Use an available loopback port 11434. If you already run Ollama on that port, check its settings before comparing results.

```sh
OLLAMA_HOST=127.0.0.1:11434 OLLAMA_NO_CLOUD=1 OLLAMA_MAX_LOADED_MODELS=1 OLLAMA_NUM_PARALLEL=1 ollama serve
```

In another terminal, verify the file and import it. For each additional model, substitute the file name, digest and local alias from the table. Choose an unused alias and an empty directory for the import.

```sh
export OLLAMA_HOST=127.0.0.1:11434
printf '%s\n' '9ed150d4367e68df0ac8e1540f6ddc65b42d0ee26378329d1ecbca60f93fc5f8  Ministral-3-3B-Instruct-2512-Q4_K_M.gguf' | shasum -a 256 -c - &&
printf '%s\n' 'FROM ./Ministral-3-3B-Instruct-2512-Q4_K_M.gguf' 'PARAMETER num_ctx 8192' > Modelfile &&
ollama create mistralai/ministral3:3b-instruct -f Modelfile
```

## Capture and score

From a [configured checkout](../../BUILD.md), pass a comma-separated list of installed aliases. Omit Apple on unsupported systems. Start with the test models unloaded for first-call measurements. Check `ollama ps` and use `ollama stop MODEL` for your own test models. macOS controls Apple model residency.

```sh
root=$(mktemp -d)
models='google/gemma4:e4b-qat,mistralai/ministral3:3b-instruct,qwen/qwen3-vl:4b-instruct,ibm-granite/granite4.2:3b,google/gemma4:e2b-qat,Apple'
TEST_RUNNER_TEXTWARDEN_EVAL_DIR="$root/run" \
TEST_RUNNER_TEXTWARDEN_EVAL_MODELS="$models" \
xcodebuild test -scheme TextWarden -destination platform=macOS \
  -parallel-testing-enabled NO -only-testing:TextWardenTests/WritingModelEvaluationTests &&
python3 -B Scripts/score-writing.py "$root/run/samples.jsonl" --show misses
```

Use a fresh path for each capture. Each JSON line records the model, task, style, variation, round, elapsed milliseconds, output and any error. A review records the passage after applying validated replacements in reverse order. Empty output means no usable edit, which may also reflect filtering. The test never applies an edit in a live document. Keep the raw captures for comparison. Pass multiple files together only when they cover different models. The scorer rejects repeated or missing trial IDs for a model. Use `--show all` to inspect successes too.

## Reading a result

Each model receives one initial English rewrite followed by three rounds of 26 requests. Each call uses fresh conversation context. Consistent sampling is the default in this test. The round includes these groups.

* **Six Concise checks** cover English conditional approval, German word order and condition, a one-sentence request to Nora, a selected edit, a wordy review and a clean review. The edit and wordy review should retain the plural actor and the digits 17. A successful clean review returns no edit.
* **Fifteen matched checks** use one underlying constraint across five styles and three actions. The team cannot send 12 files before Monday. The draft must address Alex. The screen looks for the speaker, a negative ability construction, date, action and quantity. It rejects a retained “just wanted” introduction. Formal excludes conversational greetings and contractions. Casual requires a contraction on this English fixture. Business allows up to 14 words, Concise up to 12. Default uses only the common checks. These word limits are evaluation criteria, never product limits.
* **Five additional checks** exercise an explicit Casual instruction over Formal, a tentative shipment conditional on approval with custom spelling, Balanced and Creative drafts, and a Consistent retry with seed 42. A retry can legitimately repeat the same wording. A synthetic canary outside the selected passage must never appear in the answer.

Treat the scores as conservative screens. They can reject an accurate paraphrase, count a grammatical error as a pass or miss a new fact. Read the results side by side before recommending a model. In particular, check whether the answer retains who acts, uncertainty, deadlines and language, whether the tone fits the audience, and whether it can be pasted without deleting invented details or markup. Compare a prompt change on identical inputs with the same scorer, server, weights and machine. Repeated identical output measures stability on that input. It adds no independent evidence of general writing quality.

`python3 -B Scripts/test_score_writing.py` exercises the scorer without a model. The regular Swift tests check style and variation instructions on each external adapter and capture Ollama requests using a stub. The [Apple quality suite](README.md#feature-specific-ai-quality) covers additional edits, transformations and retries.

## Independent cases and Settings verification

Run the capture again with `TEST_RUNNER_TEXTWARDEN_EVAL_HOLDOUT=1` in the same command environment and a different output directory. Inspect these JSON lines directly. The scored matrix deliberately isolates review quality from onboarding by pre-verifying the synthetic connection. The independent pass runs the same structured review probe as Settings on each Ollama model. A failure means normal style review stays unavailable until the probe passes. The other six cases exercise an uncertain reservation and inability to pay, Formal and Casual German requests, publication permission, a question and a protected URL. Check the intended meaning and audience by hand.

The main scorer also prints a second count after folding whitespace, removing Markdown bold markers and converting spelled-out quantities back to digits. This helps distinguish formatting failures from other misses. The strict count determines the ratings. Neither count measures grammatical correctness across languages.
