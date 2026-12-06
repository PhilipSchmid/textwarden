# Comparing grammar engines

Run `make grammar-eval` on a Mac with the build prerequisites and a LanguageTool server on port 8081. For one engine, use `make grammar-eval EVAL_ENGINE=Harper` (works offline) or `make grammar-eval EVAL_ENGINE=LanguageTool`. A failed server check fails the run. Ordinary tests validate the corpus and scoring without contacting a server.

## Measured results

On 7 December 2026, a Release build on an Apple M5 Pro running macOS 27.2.1 and Xcode 27.2 checked 72 distinct synthetic documents. The engines were bundled Harper 3.3.0 (`def87ae`) and stock Homebrew LanguageTool 6.8 on loopback. The Mac used the Swiss region and American English. The English set contained 23 annotated errors and 29 clean controls. The nine-language set contained 10 errors and their 10 controls.

| Engine and language | Repairs (first choice) | Clean controls | Correction F1 · rating | Warm median / p95 | Speed rating |
| --- | ---: | ---: | ---: | ---: | ---: |
| Harper, American English | 16/23 (14) | 28/29 | 80.0% · 3/5 | 20.2 / 43.2 ms | 3/5 |
| LanguageTool, US English | 18/23 (18) | 27/29 | 83.7% · 3/5 | 6.3 / 9.9 ms | 5/5 |
| LanguageTool, Automatic on English | 18/23 (18) | 27/29 | 83.7% · 3/5 | 6.2 / 9.3 ms | 5/5 |
| LanguageTool, nine explicit languages | 9/10 (8) | 10/10 | 94.7% · 4/5 | 145.9 / 542.9 ms | 1/5 |
| LanguageTool, Automatic on those languages | 9/10 (8) | 10/10 | 94.7% · 4/5 | 138.0 / 538.1 ms | 1/5 |

Both integrations preserved every annotated repair offered by their direct reference on these documents. The comparison exposed two Harper spelling alternatives that the shared filter previously discarded. For *adress* and *intresting*, the editor now offers *address* and *interesting* alongside *a dress* and *int resting*. This increased Harper's editor result from 14 to 16 repairs. Its remaining extra finding flagged the grammatical repetition in “I had had enough.”

LanguageTool's raw English response had four extra findings and the editor showed two. The remaining ones flagged a deliberate misspelling inside inline code and a valid decomposed spelling of *café*. On the non-English set the server missed the agreement error in “Les petites filles joue dans le jardin” in both modes. Replaying the English corpus directly with `level=picky` gave the same repairs and rule IDs as the default level on this server.

Each English row includes 156 warm calls and each multilingual row includes 60. The multilingual run switches among languages, which is a different workload from writing continuously in one language. Corpus composition, server version, hardware and network latency all affect the ratings. Settings links here so readers can see the workload behind each score.

## What the numbers mean

Both engines check the same American English samples. LanguageTool also checks a separate set in German, French, Spanish, Italian, Portuguese, Dutch, Polish, Russian and Ukrainian. Its explicit and Automatic results appear separately. Harper supports English. All inputs are synthetic. The run uses fresh preferences, the bundled vocabulary switches, an empty personal vocabulary and no macOS learned words. LanguageTool requests go to `127.0.0.1`.

Each annotated error has one intended edit and a corresponding clean control. Additional clean documents cover names, technical terms, valid repetition and literal code. To add a case, edit [the JSON corpus](../../Tests/Fixtures/grammar-comparison.json). Supply an ID, language code, clean document, optional erroneous input and any other acceptable corrected documents. Keep one intended error per input. Each returned edit is applied to the original document. Different replacement spans can earn the same credit. Straight and curly apostrophes are treated alike.

| Measure | How to read it |
| --- | --- |
| Repairs and first choice | Count an error once if any offered suggestion produces an accepted document. First choice counts fixes offered first within a finding. |
| Extra findings | Count every other finding, including duplicates, alerts on clean controls and alerts with no accepted edit. A stylistic advisory may count as an extra even when a writer would welcome it. |
| Quiet controls | Clean documents that received zero findings, divided by all clean documents. |
| Correction F1 | Twice the number of repairs divided by the sum of annotated errors and returned findings. The rating rises from 1 to 5 at F1 scores of 50%, 70%, 85% and 95%. |
| Speed | Median and 95th-percentile wall time from selecting the engine through shared filtering. Warm p95 at or below 10, 30, 100 or 300 ms earns 5, 4, 3 or 2 points. Slower runs earn 1. |

The first pass scores accuracy once and reports its p95 separately. Three further passes through the corpus supply warm timings. Both use nearest-rank percentiles. The server may already be warm and may cache repeated sentences. Timings include loopback HTTP for LanguageTool and exclude host text extraction, typing debounce, popover rendering and the separate reference checks.

The Xcode result bundle contains a per-case attachment for every engine and language mode. A rank of zero means no offered edit produced an accepted document. The comparison fails if the direct engine repairs an annotated error and the editor pipeline loses every accepted repair for that case. Changes in engine accuracy and timing appear in the report. Compare three stages to locate a difference.

1. **Direct engine.** The pinned Harper library checks Markdown with its curated dictionary and rules and applies its native suggestions. For LanguageTool, replay the app's request and apply the server's original UTF-16 replacement ranges independently.
2. **TextWarden adapter.** The selected engine runs with TextWarden's dictionaries, rule configuration and range conversion.
3. **After shared filtering.** The editor pipeline applies category, dictionary and ignore preferences. These are the corrections scored for the user.

## Integration details

Harper receives the English dialect, six optional word lists, four punctuation settings and language exclusions through the Rust bridge. Its Markdown parser skips inline code. TextWarden supplies its own readability analysis and punctuation-spacing check. The app also resolves overlapping findings. These choices can change the set and order of corrections relative to stock Harper.

LanguageTool receives the original passage as a form-encoded `POST /v2/check`, the writing language, and any disabled server categories and rule IDs. Automatic supplies English, German and Portuguese regional preferences. Explicit regional codes select the dictionary directly. The tested server advertises six regional English codes. TextWarden maps its Indian dialect setting to British English on this path. TextWarden leaves the rule level at the server default and has no mother-tongue preference to send. The bundled vocabulary switches and personal dictionaries filter spelling locally. [LanguageTool HTTP API](https://languagetool.org/http-api/languagetool-swagger.json)

The browser and Sketch Pad share the selected-engine entry point. Native monitoring captures the same settings and uses the same result filter, with its own scheduling and host-specific exclusions. Local LanguageTool requests can split long passages at the configured request limit. Context across a split and Markdown markup in plain-text server requests can affect results.
