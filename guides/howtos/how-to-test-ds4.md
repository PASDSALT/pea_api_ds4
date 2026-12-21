# How to test ds4 and update response fixtures

Run these commands from a `pea_api_ds4` checkout.

## Offline checks

Run the full quality gate without a `ds4-server`:

```sh
mix deps.get --check-locked
mix check
```

`mix check` runs formatting, strict compilation, Credo, ExDoc, offline tests, and Dialyzer. Live server tests (`:ds4`) are excluded by default.

To run the standalone offline loopback demo:

```sh
mix run examples/offline.exs
```

## Live server tests

Build and start [ds4](https://github.com/antirez/ds4) using its setup instructions with a context size of `32768`. The overflow test sends a large prompt designed to exceed that context size.

With the server running at `http://127.0.0.1:8000`, run:

```sh
mix test --include ds4
```

To target another endpoint or model id, set the test-suite environment variables:

```sh
PEA_DS4_BASE_URL=http://ds4.example.test:8000 \
PEA_DS4_MODEL=deepseek-v4-flash \
  mix test --include ds4
```

These variables configure the live test suite only. For application requests, set model options or `config :pea, Pea.API.Ds4`.

## Response fixtures

The checked-in captures record responses from `ds4` commit `6289c51` serving DeepSeek V4 Flash Q4. Record the server revision and model whenever you refresh them.

Capture text and tool-call responses into temporary files:

```sh
mix pea.capture --provider ds4 --model deepseek-v4-flash \
  --base-url http://ds4.example.test:8000 --out tmp/ds4_messages_haiku.sse

mix pea.capture --provider ds4 --model deepseek-v4-flash \
  --base-url http://ds4.example.test:8000 --tools \
  --out tmp/ds4_messages_haiku_tools.sse
```

Inspect the decoded responses before replacing fixtures:

```sh
mix pea.capture --provider ds4 --model deepseek-v4-flash \
  --decode tmp/ds4_messages_haiku.sse

mix pea.capture --provider ds4 --model deepseek-v4-flash \
  --decode tmp/ds4_messages_haiku_tools.sse
```

Verify that both captures succeeded and contain no sensitive content. Captures store the raw response body without redaction, and the tool fixture must contain a `get_weather` call for Melbourne.

Copy the reviewed captures into `test/fixtures/` and run the offline suite:

```sh
cp tmp/ds4_messages_haiku.sse test/fixtures/ds4_messages_haiku.sse
cp tmp/ds4_messages_haiku_tools.sse test/fixtures/ds4_messages_haiku_tools.sse
mix test
```

The fixture tests assert specific ids, text, and token counts from the checked-in captures. Review any changed values before updating assertions while preserving checks for SSE framing, event order, usage fields, and fragmented tool-call arguments.

The `max_tokens` capture (`max_tokens: 4`) and the two HTTP 400 error fixtures are recorded separately.
