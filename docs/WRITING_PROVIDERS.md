# Writing providers

[Compare local Ollama models with Apple Intelligence](WRITING_PROVIDER_MODELS.md) for ratings, response times and setup instructions.

During setup, choose **Change…** on the **AI Writing Assistant** page. Select a provider and model, review the destination, then choose **Use provider**. For an external model, run **Test connection** to enable suggestions. Choose a writing style and continue. Automatic review stays off unless you enable it separately in Settings.

To change providers later, open **Settings → Integrations → Writing Providers → Change…**. Choose a service, enter its key or server address, then browse and search the live model catalog. OpenRouter also lists the upstream routes for the selected model. Opening Settings and selecting a service do not request a catalog. **Browse models** and refresh request metadata directly from the selected service without sending writing. The picker keeps the results in memory while it is open and clears them on refresh. A failed refresh offers a retry. Cloud choices require a matching price from the provider. The picker shows separate input and output rates in USD per million tokens. OpenRouter’s model list shows reference prices. Check the exact route on the next screen. Review the destination and choose **Use provider** to activate it and save any entered key in this Mac’s private Keychain. TextWarden Dev keeps keys in memory only until you quit and uses a separate usage file. Cancel leaves the active connection in place. Apple Intelligence is the default and macOS manages its model. Writing style and feature controls are in **Style & Readability**.

| Provider | Setup |
| --- | --- |
| OpenAI, Anthropic, xAI | Use an API key from the selected vendor and an available text model. |
| Proton Lumo | Create a [Lumo API key](https://lumo.proton.me/docs/api), select an active chat model and confirm independent billing. Requests go to `https://lumo-api.proton.me/v1`. Proton charges API credits. Check your balance with Proton before enabling automatic review. |
| OpenRouter | Choose a model and upstream provider from the lists. Requests pin that upstream, disable fallbacks, and cap token rates at the selected route’s prices. If no eligible route is available, the request fails. |
| Ollama | Start the server and install a model with local weights. The default server is on this Mac at `http://127.0.0.1:11434/v1`. |
| Remote Ollama | Use the server’s HTTPS address ending in `/v1`. Choose a model installed on that server and confirm billing. Ollama models that forward requests to the cloud remain blocked. |
| OpenAI-compatible server, including vLLM | Enter the API base URL, select a model and confirm billing. Remote addresses require HTTPS. |

## User-managed billing

For Proton Lumo, remote Ollama and custom OpenAI-compatible servers, review the server and model, check **I manage billing independently**, then choose **Use provider**. Your server may charge for requests. TextWarden records requests and returned token counts without applying its monthly allowance, even if the allowance is zero. Set any spending cap with the server operator.

Consent applies only to the selected provider, address and model. Changing the connection clears it. To stop requests, choose **Revoke consent** in Writing Providers. To resume, choose **Change…** and confirm billing again. Automatic review still requires a successful connection test and a separate opt-in. Its daily limit and five-minute interval still apply.

OpenAI, Anthropic, xAI and OpenRouter always require official prices and a sufficient allowance. If a price lookup fails, the request stops. You cannot opt out by entering a provider’s API host as a custom server.

## Writing and spending controls

An explicit style check reviews the selection in a supported editor or the whole editor when there is no selection. In Sketch Pad, a manual style check reviews the current document. Quick Rewrite sends the selection. Compose sends the instruction and any explicitly selected passage. Each request starts fresh and includes the chosen writing style. The model and its operator control retention and output quality. TextWarden checks the source again before applying a proposal. Test connection sends two short samples to check text generation and structured style suggestions. A provider may charge for both.

TextWarden scores readability locally. Apple Intelligence can check a difficult sentence on your Mac. With another provider, open the purple underline and choose **Rewrite** to send that sentence to the named provider. Hovering alone sends nothing. If the model returns no change, TextWarden hides that underline in the current editor until you edit the sentence. A failed request leaves the underline available for another try.

External background review is off by default. Enabling it authorizes sending an edited paragraph from eligible apps and sites after 15 seconds idle and 20 changed words. Automatic requests are at least five minutes apart, with a daily limit of 5, 10, 20, 50 or 100. New opt-ins start at 20. Existing automatic reviews keep their limit of five until you change it. The initial monthly allowance is US$10 across manual and automatic calls to OpenAI, Anthropic, xAI and OpenRouter. Every request to these providers must fit within the remaining allowance, including Quick Rewrite, Compose, style checks, automatic reviews and each sample in a connection test. A zero allowance stops requests to these four providers. There is no one-time override. If earlier charges this month have an unknown cost, these providers pause until the next month. Usage is stored locally as aggregate counts and costs. Interrupted requests can still be charged and retain their reserved estimate. The provider’s invoice determines actual charges. **Check OpenRouter key limit** retrieves the remaining per-key credit directly from OpenRouter without sending writing or generating tokens. [OpenRouter credit limits](https://openrouter.ai/docs/api/reference/limits)

## Where prices come from

TextWarden retrieves prices when you browse models and saves only the selected connection’s rates, source and retrieval time. It keeps no catalog on disk and makes no scheduled pricing checks. After 24 hours, the next writing request refreshes the price first. If the source is unavailable, has changed format or no longer lists a matching rate, the request stops before any writing is sent. Browse again to refresh sooner.

| Provider | Official source |
| --- | --- |
| OpenAI | The model ID must match the [standard text pricing table](https://developers.openai.com/api/docs/pricing.md). |
| Anthropic | The model’s catalog display name must match the [Claude pricing table](https://platform.claude.com/docs/en/about-claude/pricing.md). |
| xAI | The authenticated [language model catalog](https://api.x.ai/v1/language-models) includes text token prices. |
| OpenRouter | [Model metadata](https://openrouter.ai/api/v1/models) and the selected model’s [route prices](https://openrouter.ai/docs/api/api-reference/endpoints/list-endpoints) determine which options appear. TextWarden sends [price limits](https://openrouter.ai/docs/guides/routing/provider-selection#price-limits) with each request. |

Public pricing pages receive no API key or writing. When the source lists separate rates for longer contexts, TextWarden uses the higher rates to reserve spending. Local Ollama and Apple Intelligence need no external pricing requests.

## What the usage numbers mean

**Settings → Integrations → Writing Providers → Monthly usage** shows this Mac’s activity for **This month** and **Previous month**. The previous month is read-only. Its totals use the charges and estimates recorded at the time. Switching providers or models keeps both months. Older months are discarded when the ledger rolls forward. Expand **Usage by model** to see manual and automatic requests and the input and output tokens the provider returned. A request counts as soon as TextWarden reserves it. A missing token count adds nothing to the total, even if the provider processed the request.

| Connection | How TextWarden accounts for it |
| --- | --- |
| Ollama on this Mac | The cost column shows **On this Mac**. Local requests have no provider charges. The allowance controls stay hidden. Switching to a local model keeps the saved limit and this month’s charges from other providers. |
| OpenRouter | TextWarden uses the cost from the generation response when available. With your own upstream key it also needs the upstream inference cost. If the cost is incomplete, TextWarden estimates using the routing price ceilings. |
| xAI | When available, the [reported cost in USD ticks](https://github.com/xai-org/xai-sdk-ts/blob/main/src/generated/types.ts) is divided by 10 billion to obtain dollars. Otherwise TextWarden estimates the charge using token counts. |
| OpenAI and Anthropic | The estimate is input tokens times the input rate plus output tokens times the output rate. Rates are in dollars per million tokens, so the sum is divided by one million. |
| Remote Ollama and custom servers | The cost column shows **User-managed billing**. These calls stay separate from local Ollama and from previous paid charges, which remain visible. |

The four priced providers share one allowance on this Mac. It resets on the first day of each calendar month in the time zone shown above the usage table. The configured amount stays the same. Travel does not reset the allowance. Requests that finish after midnight count toward the month they started in. It cannot enforce a provider account balance or include spending from other apps or devices. TextWarden reserves an estimated maximum before sending a priced request. A reported cost replaces the estimate. If a response lacks both a usable cost and the counts needed for an estimate, the reservation remains. This can also happen on a timeout. TextWarden does not download invoices. Discounts, caching and price changes can affect the actual bill.

## Style and creativity

Compose starts with the saved style. Choosing another style in the panel affects that request. An explicit instruction such as “write casually” takes priority over the default. Quick Rewrite and style review use the saved style. Review the result, especially when it contains promises, conditions or deadlines.

Every external provider gets the selected style and variation in its instructions. Ollama and compatible servers also receive temperature `0`, `0.3` or `0.5` for Consistent, Balanced or Creative. Hosted models use their own sampling defaults. [Apple Intelligence](FOUNDATION_MODELS.md#sampling-presets) uses native sampling options.

For an explicit Compose retry, TextWarden asks for a different phrasing. Where it sends a temperature it uses at least `0.1` so the model can vary its answer. Ollama receives a bounded seed on retry through its [chat completions API](https://docs.ollama.com/api/openai-compatibility). Providers can still return the same answer.

## Request context

Each inference request contains instructions and the current source. TextWarden does not attach a conversation ID, a previous answer, an editor URL, or another document. **Try another** starts a fresh request. Regenerating a specific style suggestion includes that suggestion’s rejected wording. A dated model snapshot can reduce changes between releases where the provider offers one. Model output can still vary with model updates and provider settings. The app verifies that a style suggestion matches the source, but the author should still check meaning, names, conditions, and numbers before applying it.

OpenRouter sends requests to the selected upstream under its routing and data-collection settings. Provider-side caching and retention depend on the account, endpoint and model. A compatible server can forward traffic elsewhere, including a server running on this Mac. For Ollama, TextWarden checks installed-model metadata before generation and rejects cloud models. [OpenRouter provider routing](https://openrouter.ai/docs/guides/routing/provider-selection) · [Ollama cloud models](https://docs.ollama.com/cloud)

On a timeout or connection loss, TextWarden preserves the editor and offers a fresh user-triggered attempt. The server may already have received the original request. Keep a provider-side account or key budget as well if you need a hard billing limit.
