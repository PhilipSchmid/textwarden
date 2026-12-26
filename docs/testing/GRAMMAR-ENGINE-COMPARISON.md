# Comparing grammar engines

Run `make grammar-eval` on a Mac with the build prerequisites and a LanguageTool server on port 8081. For one engine, use `make grammar-eval EVAL_ENGINE=Harper` or `make grammar-eval EVAL_ENGINE=LanguageTool`. Both engines can run without internet access after setup. LanguageTool needs the local server to be running. A failed request fails the run. Allow about 23 minutes for the full comparison on the tested configuration. Ordinary tests validate the corpus and scoring without contacting a server.

## Measured results

On 7 December 2026, I tested a Release build on an Apple M5 Pro with macOS 27.2.1 and Xcode 27.2. The engines were bundled Harper 3.3.0 (`def87ae`) and stock Homebrew LanguageTool 6.8 running on the same Mac. The Mac used the Swiss region and the American English dialect. In Grammar settings, open **Compare grammar engines** to see the ratings for a selected writing language.

| Engine | Language | Writing language | Repairs / 100 (first choice) | Extra findings | Quiet / 120 | Correction F1 · accuracy | Warm median / p95 | Speed |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Harper | English | Built in | 56 (51) | 4 | 118/120 | 70.0% · 3/5 | 4.5 / 30.3 ms | 3/5 |
| LanguageTool | English | en-US | 69 (65) | 4 | 118/120 | 79.8% · 3/5 | 6.5 / 9.6 ms | 5/5 |
| LanguageTool | English | Automatic | 69 (65) | 4 | 118/120 | 79.8% · 3/5 | 6.2 / 9.1 ms | 5/5 |
| LanguageTool | German | de-DE | 57 (50) | 7 | 120/120 | 69.5% · 2/5 | 399.0 / 453.4 ms | 1/5 |
| LanguageTool | German | Automatic | 56 (50) | 21 | 113/120 | 63.3% · 2/5 | 451.1 / 487.5 ms | 1/5 |
| LanguageTool | French | fr | 77 (65) | 4 | 120/120 | 85.1% · 4/5 | 531.5 / 547.0 ms | 1/5 |
| LanguageTool | French | Automatic | 77 (65) | 4 | 120/120 | 85.1% · 4/5 | 523.8 / 539.3 ms | 1/5 |
| LanguageTool | Spanish | es | 68 (62) | 2 | 120/120 | 80.0% · 3/5 | 3.5 / 6.0 ms | 5/5 |
| LanguageTool | Spanish | Automatic | 67 (61) | 35 | 112/120 | 66.3% · 2/5 | 3.7 / 26.1 ms | 4/5 |

### Which corrections reached the editor?

| Engine and explicit language | Spelling | Agreement and inflection | Usage and syntax | Punctuation and mechanics | Direct engine repairs | Editor repairs |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Harper, English | 25/25 | 8/25 | 9/25 | 14/25 | 54/100 | 56/100 |
| LanguageTool, English | 24/25 | 14/25 | 13/25 | 18/25 | 69/100 | 69/100 |
| LanguageTool, German | 22/25 | 10/25 | 2/25 | 23/25 | 57/100 | 57/100 |
| LanguageTool, French | 24/25 | 21/25 | 10/25 | 22/25 | 77/100 | 77/100 |
| LanguageTool, Spanish | 25/25 | 12/25 | 7/25 | 24/25 | 68/100 | 68/100 |

The run found an integration issue on ordinary English words. The server suggested capitalizing *tuesday*, *january*, *friday* and *boston*, but TextWarden treated each as a recognized personal name and hid the correction. Preserving those suggestions raised the English LanguageTool result from 65 to 69 repairs. The direct-reference check passed for every rated language and mode. On English, Harper also gained two repairs over the direct library in this configuration.

Automatic selected the Swiss spelling preference on this Mac. Six clean Germany-German passages triggered the Swiss spelling rule, including *Straße* → *Strasse*. The seventh triggered French rules. For Spanish, eight clean passages triggered rules from other languages, including Catalan, Portuguese, Italian and French. Choosing Spanish left all 120 controls quiet.

Across the six additional languages, LanguageTool repaired 6/6 spelling errors with the explicit language and 6/6 with Automatic. The respective quiet-control counts were 6/6 and 6/6.

Most samples are short (median 8–9 words per language, range 3–47). The dots summarize these samples on one machine. They can change with the corpus, hardware, server configuration, connection or engine version. When updating the ratings, run the full comparison and copy the explicit-language speed and accuracy grades to the engine picker.

### What does TextWarden add to Harper’s check time?

At `1ea0aae`, the Release app took 20.3 ms at the median and 46.9 ms at p95 in a repeat run. The bridge read memory before and after every analysis by refreshing every running process. In isolation, those two reads took 13.7 ms at the median. Asking for TextWarden’s process ID alone took 0.095 ms for the pair and still supplied both memory readings.

With the narrower reads, three Release runs over all 220 English passages measured warm median/p95 times of 5.0/30.1, 4.3/30.8 and 4.5/30.3 ms. The table reports the median of each statistic across the three runs. All three p95 values fell just above the 30 ms threshold for four dots. Every run repaired 56 of 100 errors and left 118 of 120 controls quiet. The editor and direct-reference records matched the earlier run on every passage. A standalone reusable Harper linter with its stock dictionary took 0.69 ms at the median on the first pass and 0.15 ms on the repeat. The Settings rating measures delivery through TextWarden with its dictionaries, rules and filtering enabled.

### How much does the LanguageTool server configuration matter?

The ratings above use the local 6.8 server's defaults. To isolate the server cost, I warmed a fresh server with eight passages per language, then sent 40 previously unseen passages per language in shuffled order over loopback. I repeated the experiment with only `pipelineCaching=true` changed. This allows LanguageTool to reuse an initialized checker for compatible requests. The sentence-result cache stayed disabled. The table gives median HTTP round-trip time in milliseconds.

| Language | Default, explicit | Default, Automatic | Pipeline caching, explicit | Pipeline caching, Automatic |
| --- | ---: | ---: | ---: | ---: |
| English | 8.0 | 8.5 | 2.9 | 2.8 |
| German | 412.4 | 483.9 | 6.1 | 6.0 |
| French | 536.1 | 543.6 | 4.7 | 5.0 |
| Spanish | 4.7 | 5.2 | 2.4 | 2.4 |

Each passage produced the same finding count and reported language with both configurations. In a separate direct run over all 220 English passages, repeat p95 was 10.2 ms in explicit mode and 9.9 ms in Automatic. English is close to the 10 ms boundary between four and five dots. [LanguageTool server configuration](https://dev.languagetool.org/http-server)

## Setup and memory

The setup score describes the steps for a new local installation. Harper earns **5/5** because it ships with TextWarden and is ready at first launch. Local LanguageTool earns **3/5** because the user installs the server, starts it and tests the connection. These are setup judgments. Speed and correction accuracy come from the corpus.

Run `make grammar-memory` on macOS with the Homebrew `languagetool` formula installed. Each run launches a fresh Release test host per engine and a fresh stock LanguageTool JVM on a dedicated loopback port. The installed TextWarden app and any existing LanguageTool service are outside the measurement. Both engines use explicit American English and the same 220 passages, once to warm up and again to measure. The test samples physical footprint after each check and its shared filtering step. It adds the app and server samples before computing the median. Units are decimal MB.

| Engine and run | Before first check, app / server (MB) | Warm median, app / server (MB) | Warm combined median (MB) | Highest sampled total (MB) |
| --- | ---: | ---: | ---: | ---: |
| Harper 1 | 89.3 / — | 375.1 / — | 375.1 | 375.2 |
| Harper 2 | 87.6 / — | 374.7 / — | 374.7 | 374.9 |
| Harper 3 | 87.8 / — | 372.7 / — | 372.7 | 372.7 |
| LanguageTool 1 | 89.4 / 469.9 | 101.4 / 936.7 | 1,038.0 | 1,041.2 |
| LanguageTool 2 | 87.9 / 481.2 | 99.3 / 973.0 | 1,072.4 | 1,074.7 |
| LanguageTool 3 | 90.9 / 473.3 | 102.5 / 966.2 | 1,068.7 | 1,070.4 |

These whole-app trials preceded the change to sample only TextWarden’s process. The median warm total was **375 MB for TextWarden with Harper** and **1.07 GB for TextWarden with local LanguageTool**. The LanguageTool server accounted for roughly 966 MB. A remote server uses that memory on its own host. The app figures include the XCTest host. Server configuration, active languages and passage length can change the footprint, and brief allocations during a check can exceed the sampled maximum.

### How much memory does Harper itself add?

Settings rounds the engine-only measurements to the nearest 25 MB. Harper’s 199.2 MB displays as **≈ 200 MB** and LanguageTool’s 966.2 MB server footprint displays as **≈ 975 MB**.

Run `make harper-memory` on macOS. Each configuration gets its own Release Rust process. It loads the same 220 English passages, records a baseline before initializing Harper, warms up with one pass, then records macOS physical footprint after each check in a second pass. The control reads the same corpus with checking switched off. These processes run independently of TextWarden, Swift and XCTest.

| Rust configuration | Warm process (MB) | Added above baseline (MB) | Added across three trials (MB) | Highest lifetime peak (MB) |
| --- | ---: | ---: | ---: | ---: |
| Corpus only | 2.5 | 0.0 | 0.0–0.0 | 2.5 |
| Harper library alone | 201.7 | **199.2** | 199.0–199.3 | 201.8 |
| TextWarden’s Rust analyzer, six optional word lists off | 165.5 | **163.0** | 160.1–163.6 | 193.2 |
| TextWarden’s Rust analyzer, default word lists on | 236.0 | **233.5** | 233.0–236.0 | 302.5 |

The first two numeric columns report the median across three fresh processes per configuration. Each starts at about 2.5 MB. The lifetime peak includes temporary allocations. The library-alone path uses the bundled Harper revision, its curated dictionary and a reusable linter. At the time of this measurement, the production path used TextWarden’s merged dictionary and built the linter per check. Switching on the six word lists in that same production path added about 70 MB to the warm footprint. Subtracting the two production measurements isolates the effect of that setting on this workload. Subtracting the library-alone result from either app total would mix different configurations and processes.

## What the numbers mean

The rated corpus has 220 distinct documents per language. English (US), German (Germany), French and Spanish each have 25 spelling errors, 25 agreement or inflection errors, 25 usage or syntax errors, and 25 punctuation, spacing or capitalization errors. Every error is paired with a corrected control. Another 20 clean-only examples per language exercise false alarms. Each language includes at least eight multi-paragraph inputs, alongside short messages and ordinary sentences. For example, German exercises case after prepositions, French includes past-participle agreement, and Spanish includes accent contrasts and the subjunctive.

Both engines see the same English documents. LanguageTool also checks German, French and Spanish with the writing language set explicitly and again with Automatic. Italian, Brazilian Portuguese, Dutch, Polish, Russian and Ukrainian each have one spelling case and its clean counterpart. These 12 additional documents serve as integration smoke tests. The runner reports them without assigning a rating.

The 892 documents are original, purpose-written fixtures. The categories have equal weight by design. This measures performance on known corrections and clean passages. Everyday error frequencies, regional variants beyond the selected settings, and open-ended rewrites would require separate evaluation. The corrected counterparts share context with their erroneous inputs. The warm pass reuses the same documents and adds no accuracy samples.

The harness uses fresh preferences, the bundled vocabulary switches, an empty personal vocabulary and no macOS learned words. LanguageTool requests go to `127.0.0.1`. To add a case, edit [the JSON corpus](../../Tests/Fixtures/grammar-comparison.json). Supply an ID, language code, category, clean document, optional erroneous input and any other acceptable corrected documents. Use `control` for clean-only documents. Keep one intended error per input. Each returned edit is applied to the original document. Different replacement spans can earn the same credit. Straight and curly apostrophes are treated alike, as are ordinary, nonbreaking and narrow nonbreaking spaces. An extra or missing space still counts.

| Measure | How to read it |
| --- | --- |
| Repairs and first choice | Count an error once if any offered suggestion produces an accepted document. First choice counts fixes offered first within a finding. |
| Extra findings | Count every other finding, including duplicates, alerts on clean controls and alerts with no accepted edit. A stylistic advisory may count as an extra even when a writer would welcome it. |
| Quiet controls | Clean documents that received zero findings, divided by all clean documents. |
| Correction F1 | Twice the number of repairs divided by the sum of annotated errors and returned findings. The rating rises from 1 to 5 at F1 scores of 50%, 70%, 85% and 95%. |
| Speed | Median and 95th-percentile wall time from selecting the engine through shared filtering. Warm p95 at or below 10, 30, 100 or 300 ms earns 5, 4, 3 or 2 points. Slower runs earn 1. |

The first pass scores accuracy once and reports its p95 separately. A second pass through every rated document supplies 220 warm timings per engine, language and mode. Both use nearest-rank percentiles. The server may already be warm and may cache repeated sentences. Timings include loopback HTTP for LanguageTool and exclude host text extraction, typing debounce, popover rendering and the separate reference checks.

The Xcode result bundle contains a per-case attachment for every engine and language mode. A rank of zero means no offered edit produced an accepted document. The comparison fails if the direct engine repairs an annotated error and the editor pipeline loses every accepted repair for that case. Changes in engine accuracy and timing appear in the report. Compare three stages to locate a difference.

1. **Direct engine.** The pinned Harper library checks Markdown with its curated dictionary and rules and applies its native suggestions. For LanguageTool, replay the app's request and apply the server's original UTF-16 replacement ranges independently.
2. **TextWarden adapter.** The selected engine runs with TextWarden's dictionaries, rule configuration and range conversion.
3. **After shared filtering.** The editor pipeline applies category, dictionary and ignore preferences. These are the corrections scored for the user.

## Integration details

Harper receives the English dialect, six optional word lists, four punctuation settings and language exclusions through the Rust bridge. Its Markdown parser skips inline code. TextWarden supplies its own readability analysis and punctuation-spacing check. The app also resolves overlapping findings. These choices can change the set and order of corrections relative to stock Harper.

LanguageTool receives the original passage as a form-encoded `POST /v2/check`, the writing language, and any disabled server categories and rule IDs. Automatic supplies English, German and Portuguese regional preferences. Explicit regional codes select the dictionary directly. The tested server advertises six regional English codes. TextWarden maps its Indian dialect setting to British English on this path. TextWarden leaves the rule level at the server default and has no mother-tongue preference to send. The bundled vocabulary switches and personal dictionaries filter spelling locally. [LanguageTool HTTP API](https://languagetool.org/http-api/languagetool-swagger.json)

The browser and Sketch Pad share the selected-engine entry point. Native monitoring captures the same settings and uses the same result filter, with its own scheduling and host-specific exclusions. Local LanguageTool requests can split long passages at the configured request limit. Context across a split and Markdown markup in plain-text server requests can affect results.
