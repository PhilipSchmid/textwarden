# Writing providers

[Compare local Ollama models with Apple Intelligence](WRITING_PROVIDER_MODELS.md) for ratings, response times and setup instructions.

During setup, choose **Change…** on the **AI Writing Assistant** page. Select a provider and model, review the destination, then choose **Use provider**. For an external model, run **Test style review** to enable suggestions. Choose a writing style and continue. Automatic review stays off unless you enable it separately in Settings.

To change providers later, open **Settings → Integrations → Writing Providers → Change…**. Choose a service, enter its key or server address, then browse and search the live model catalog. OpenRouter also lists the upstream routes for the selected model. Browsing fetches metadata without sending writing. Review the destination and choose **Use provider** to activate it and save any entered key in this Mac’s private Keychain. TextWarden Dev keeps keys in memory only until you quit and uses a separate usage file. Cancel leaves the active connection in place. Apple Intelligence is the default and macOS manages its model. Writing style and feature controls are in **Style & Readability**.

| Provider | Setup |
| --- | --- |
| OpenAI, Anthropic, xAI | Use an API key from the selected vendor and an available text model. |
| OpenRouter | Choose a model and upstream provider from the lists. Requests pin that upstream, disable fallbacks, and impose price ceilings. If no eligible route is available, the request fails. |
| Ollama | Start the server and install a model with local weights. The default server is on this Mac at `http://127.0.0.1:11434/v1`. |
| OpenAI-compatible server, including vLLM | Enter its Chat Completions base URL and served model name. Remote servers require HTTPS. HTTP loopback is available without credentials. |

An explicit style check reviews the selection in a supported editor or the whole editor when there is no selection. In Sketch Pad, a manual style check reviews the current document. Quick Rewrite sends the selection. Compose sends the instruction and any explicitly selected passage. Each request starts fresh and includes the chosen writing style. The model and its operator control retention and output quality. TextWarden checks the source again before applying a proposal. Test structured style review with the synthetic passage in Settings before using that feature. Testing may incur a charge.

External background review is off by default. Enabling it authorizes sending an edited paragraph from eligible apps and sites after 15 seconds idle and 20 changed words. Automatic requests are at least five minutes apart, with a maximum of five per day. The initial monthly allowance is US$10 across manual and automatic calls. A paid manual request needs confirmation if it exceeds the allowance, its model price is unknown, or earlier unpriced usage leaves the remaining balance uncertain. Automatic requests stop when their estimated maximum cannot fit. Usage is stored locally as aggregate counts and costs. Interrupted requests can still be charged and retain their reserved estimate. The provider’s invoice determines actual charges. **Check OpenRouter key limit** retrieves the remaining per-key credit directly from OpenRouter without sending writing or generating tokens. [OpenRouter credit limits](https://openrouter.ai/docs/api/reference/limits)

## What the usage numbers mean

**Settings → Integrations → Writing Providers → Monthly usage** shows this Mac’s activity for the current month. Expand **Usage by model** to see manual and automatic requests and the input and output tokens the provider returned. A request counts as soon as TextWarden reserves it. A missing token count adds nothing to the total, even if the provider processed the request.

| Connection | How TextWarden accounts for it |
| --- | --- |
| Ollama on this Mac | Local requests cost $0. The allowance controls stay hidden. Switching to a local model keeps the saved limit and this month’s charges from other providers. |
| OpenRouter | TextWarden uses the cost from the generation response when available. With your own upstream key it also needs the upstream inference cost. If the cost is incomplete, TextWarden estimates using the routing price ceilings. |
| OpenAI, Anthropic and xAI | For models with rates built into TextWarden, the estimate is input tokens times the input rate plus output tokens times the output rate. Rates are in dollars per million tokens, so the sum is divided by one million. |
| Unpriced models and servers | TextWarden marks the cost as unpriced. A request requires confirmation and automatic review is unavailable. |

TextWarden reserves an estimated maximum before sending a priced request. A reported cost replaces the estimate. If a response lacks both a usable cost and the counts needed for an estimate, the reservation remains. This can also happen on a timeout. TextWarden doesn’t download invoices or refresh its built-in prices from billing APIs. Discounts, caching and price changes can affect the actual bill.

## Style and creativity

Compose starts with the saved style. Choosing another style in the panel affects that request. An explicit instruction such as “write casually” takes priority over the default. Quick Rewrite and style review use the saved style. Review the result, especially when it contains promises, conditions or deadlines.

Every external provider gets the selected style and variation in its instructions. Ollama and compatible servers also receive temperature `0`, `0.3` or `0.5` for Consistent, Balanced or Creative. Claude Haiku 4.5 receives those temperatures too. Other hosted models use their own sampling defaults. [Apple Intelligence](FOUNDATION_MODELS.md#sampling-presets) uses native sampling options.

For an explicit Compose retry, TextWarden asks for a different phrasing. Where it sends a temperature it uses at least `0.1` so the model can vary its answer. Ollama receives a bounded seed on retry through its [chat completions API](https://docs.ollama.com/api/openai-compatibility). Providers can still return the same answer.

## Request context

Each inference request contains instructions and the current source. TextWarden does not attach a conversation ID, a previous answer, an editor URL, or another document. **Try another** starts a fresh request. Regenerating a specific style suggestion includes that suggestion’s rejected wording. A dated model snapshot can reduce changes between releases where the provider offers one. Model output can still vary with model updates and provider settings. The app verifies that a style suggestion matches the source, but the author should still check meaning, names, conditions, and numbers before applying it.

OpenRouter sends requests to the selected upstream under its routing and data-collection settings. Provider-side caching and retention depend on the account, endpoint and model. A compatible server can forward traffic elsewhere, including a server running on this Mac. For Ollama, TextWarden checks installed-model metadata before generation and rejects cloud models. [OpenRouter provider routing](https://openrouter.ai/docs/guides/routing/provider-selection) · [Ollama cloud models](https://docs.ollama.com/cloud)

On a timeout or connection loss, TextWarden preserves the editor and offers a fresh user-triggered attempt. The server may already have received the original request. Keep a provider-side account or key budget as well if you need a hard billing limit.
