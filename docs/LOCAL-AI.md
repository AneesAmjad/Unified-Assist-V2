# Local AI foundation

Unified Assist's Local AI subsystem provides a machine-local foundation for connecting desktop modules to local inference runtimes. It does not install, start, stop, or take ownership of runtime processes.

## Current scope

- AHK-owned runtime registry with separate adapters for Unsloth Studio and llama.cpp server.
- Shared OpenAI-compatible transport contract using the model-list and chat-completions endpoints.
- Machine-local settings under %LOCALAPPDATA%\UnifiedAssist\AI\LocalAI.json.
- Model discovery with explicit capability metadata only. Missing capabilities remain unclassified.
- Asynchronous PowerShell worker requests with bounded timeouts, cancellation and temporary request/response files.
- On-demand CPU, system memory, GPU, VRAM and best-effort NPU inventory.
- A small settings window available from Tray > Settings > Local AI settings, and the Action Palette.

Text Cleanup now has an explicit AI refinement action. File Triage, Automation, screenshot comparison and file editing are not yet connected.

## Runtime adapters

| Runtime | Default base URL | API-key environment variable | Endpoints |
| --- | --- | --- | --- |
| Unsloth Studio | http://127.0.0.1:8888 | UNSLOTH_STUDIO_API_KEY | /v1/models, /v1/chat/completions |
| llama.cpp server | http://127.0.0.1:9931 | Optional LLAMACPP_API_KEY | /v1/models, /v1/chat/completions |

The defaults are editable. Use the actual host and port shown by the runtime, but the current implementation accepts loopback addresses only (localhost, 127.0.0.1 and ::1). Remote hosts, embedded URL credentials, URL paths, query strings and fragments are rejected.

### Unsloth Studio

Start Unsloth Studio and enable its API in the application settings. Create an API key in Settings > API. Set the key in the Windows user environment as UNSLOTH_STUDIO_API_KEY, then restart Unified Assist so its worker processes inherit the updated environment.

Unsloth Studio typically listens on port 8888 (some configurations use 8000); use the actual URL shown by Studio. It exposes OpenAI-compatible model discovery and chat-completion endpoints. See the [Unsloth API documentation](https://unsloth.ai/docs/basics/api).

### llama.cpp server

Start llama.cpp's server bound to loopback, for example with host 127.0.0.1 and port 9931. If you choose another port (for example 8080 in a Docker port mapping), update the base URL in Local AI settings. If the server is configured with an API key, set that value in the Windows user environment as LLAMACPP_API_KEY, then restart Unified Assist.

The native server defaults to port 9931; Docker or custom launches may use a different port. See the [llama.cpp server API documentation](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md).

#### On-demand loading and idle release (dedicated llama.cpp router)

Use an installed, compatible llama.cpp build and a folder of already downloaded GGUF files. The optional foreground launcher configures a local router with model autoload, a one-model limit, idle sleep, offline operation and one inference slot:

    powershell -NoProfile -File "1- Running/Start-LocalAIRouter.ps1" -ServerPath "C:\llama.cpp\llama-server.exe" -ModelsDir "D:\Models" -Device Auto

For a CPU-only machine, use the same command with `-Device CPU`. On an integrated GPU machine, start with CPU and benchmark Auto separately using a compatible GPU build. Default context is 4096 tokens, configurable with `-ContextSize`. Default idle delay is 60 seconds, configurable with `-IdleSeconds`. Recent GPU router builds also receive an optional 512 MiB device memory margin, configurable with `-DeviceMemoryMarginMiB`; this is not a CPU RAM or model-fit guarantee. If the build lacks this optional flag, the one-model limit still applies.

Use `-AuthEnv LLAMACPP_API_KEY` if you want a bearer key, and configure that environment variable name in Local AI settings. Keep the launcher console open. Start the dedicated router yourself; Unified Assist does not launch or terminate external runtime processes. The router loads the requested model when needed and releases its model memory after idle sleep. On the next inference request it reloads automatically. Model-list refresh shows runtime-reported states when available. Unsloth remains externally managed in this milestone.

#### Live check and benchmark

1. Open Local AI settings, select the runtime, enter its actual local URL and optional API-key environment-variable name.
2. Click Test / refresh, choose a text-capable local model, and click Test chat.
3. Click Benchmark. It sends two identical synthetic log-extraction requests, not clipboard data. The results show first-request and repeat-request elapsed time, exact-answer match, and end-to-end completion-token throughput if the runtime reports token usage.
4. Keep the same GGUF quantization, context, runtime settings and power mode for a comparison. To measure a cold/wake request, ensure the model is unloaded/asleep before clicking Benchmark; the first request is not automatically cold. Repeat results can include prompt-cache reuse. These are application-level latency figures, not pure decoding throughput or time to first token.
5. The last benchmark per runtime is stored locally in LocalAI.json under that runtime's lastBenchmark field (metrics only). Record the model/build, backend and hardware separately.

#### Text Cleanup

Run the normal deterministic preview first, then click AI refine. This uses the selected machine-local default model on the existing cleaned output. It sends at most 8,000 input characters and requests at most 2,048 output tokens; oversized input is rejected rather than truncated. A failed, empty or incomplete result leaves the previous preview unchanged. Cancel AI cancels the local worker request, not the entire external runtime. The original input is never changed and the clipboard is not updated automatically. Review the result before Copy or Apply to note; an LLM can omit or invent important information. Keep deterministic cleanup and privacy masking enabled as appropriate. Use only a local model in the runtime and disable runtime-side remote services/tools if sensitive data is involved.

## Security and privacy boundaries

- Runtime requests use direct loopback HTTP(S) with redirects and proxies disabled. Unified Assist has no cloud fallback.
- API keys are referenced by environment-variable name only. Secret values are not written to the Local AI JSON configuration or diagnostics.
- Request and response payloads use unique temporary directories. The worker deletes the request file immediately after reading it; the AHK controller removes the response and directory after completion, timeout or cancellation. Directories older than 24 hours are cleaned on the next startup after an interrupted session.
- Diagnostics record operation categories and sanitized errors, not prompts, completions, model responses or API keys.
- The AHK controller selects a registered adapter and the worker accepts the shared protocol and fixed API paths.
- The initial chat contract accepts plain-text system, user and assistant messages. It does not execute tools, commands, scripts or model-generated actions.
- Disabling the Local AI module cancels outstanding worker jobs. It does not terminate or unload runtime processes.
- Unified Assist does not download models or alter runtime settings.

## Model registry and capability metadata

The runtime's /v1/models response supplies the model IDs. Unified Assist preserves capability labels only when the server explicitly returns them. It does not infer that a model supports vision, embeddings, code, audio or other task types from its name.

Explicit output modalities and model lifecycle states are also preserved if the runtime reports them. Text refinement refuses a selected model that explicitly advertises only non-text output. Default model choice remains machine-local and user-selected; automatic selection among models using measured RAM/VRAM budgets is not implemented yet.

## Hardware inventory

Hardware detection is on demand, not a startup task. It collects CPU name/core counts, system memory, GPU device names and, when nvidia-smi is available, NVIDIA VRAM totals/free memory. NPU detection is best-effort through the Windows device inventory.

VRAM for non-NVIDIA GPUs may be unavailable. The inventory is a point-in-time resource snapshot, not a compatibility or model-fit guarantee. Model requirements still depend on architecture, quantization, context length, runtime backend and offload configuration.

## Current limitations

- Non-streaming chat completions only.
- Plain-text messages and responses only; vision and other multimodal inputs are not enabled.
- llama.cpp model lifecycle is handled by its optional dedicated native router; Unsloth lifecycle remains external. No forced unload of shared runtime models.
- No automatic runtime installation, model download or automatic resource-based model ID selection.
- Ollama is intentionally not supported.
- File Triage, Automation, screenshot comparison and file editing are not integrated yet.

## Validation

Run the focused worker checks on Windows PowerShell 5.1 or later:

    powershell -NoProfile -File "1- Running/Tests/LocalAI.Tests.ps1"

Run the normal AHK include syntax validation after changing the master or module:

    powershell -NoProfile -File "1- Running/Tests/Run-AhkTest.ps1"

For Text Cleanup, run the focused native engine tests:

    powershell -NoProfile -File "1- Running/Tests/Run-AhkTest.ps1" -Name TextCleanup

A syntax check does not validate a live runtime connection, actual model sleep/reload, or AI preview interaction. Exercise those manually using the controls above.
