# Pea.API.Ds4

**Pea.API.Ds4** is a model provider package for [Pea](https://github.com/PASDSALT/pea) (Pat's Elixir Agent). It implements `Pea.API.Provider` so Pea sessions can talk to a local or self-hosted [ds4](https://github.com/antirez/ds4) inference server (`ds4-server`) over its `/v1/messages` streaming endpoint.

> **Note:** `Pea.API.Ds4` targets `ds4-server`'s `/v1/messages` endpoint (defaulting to `http://127.0.0.1:8000`). Credentials are optional and only needed when you put an authenticating reverse proxy in front of the server. The offline example and default test suite run locally against a loopback server—no running `ds4-server` or API key is required.

## Why this exists

Pea ships with a built-in local provider (`Pea.API.LocalMessages`) for servers like [Splash](https://github.com/incoai/splash) and `llama-server`, but `ds4-server` differs in ways that affect real sessions:

- **Context-overflow detection for compaction.** `Pea.API.LocalMessages` detects context overflow from `llama.cpp`'s `"exceed_context_size_error"` type string. When a prompt exceeds `--ctx` on `ds4-server`, the server instead returns HTTP 400 with generic type `"invalid_request_error"` alongside integer `n_prompt_tokens` and `n_ctx` fields. `Pea.API.Ds4` inspects those fields and classifies the failure as `:context_overflow` with both token counts attached in `error.detail`, so Pea's error handling and session compaction recognize it cleanly.
- **Server-accurate headers and provenance.** `Pea.API.Ds4` omits the `anthropic-version` header that `Pea.API.LocalMessages` sends, leaves `request_id` as `nil` unless you configure `:request_id_header` for a proxy, and records provider name `"ds4"` in session logs.
- **Focused companion packaging.** Keeping `ds4`-specific error parsing, captured response fixtures, and live server tests in their own companion package keeps Pea's core lean while letting `ds4` evolve on its own schedule.

## How it works

`Pea.API.Ds4` provides three modules built on Pea's shared `Pea.API.Messages` streaming stack:

- **Provider facade (`Pea.API.Ds4`).** Configures provider name `"ds4"` and default base URL `http://127.0.0.1:8000`, forwards your model id unchanged to `/v1/messages`, passes optional `:extra_body` fields (such as `think` or `min_p`), reads `:request_id_header` when configured for a proxy, and overrides `http_error/3` to promote responses carrying `n_prompt_tokens` and `n_ctx` to `:context_overflow`.
- **Optional bearer credentials (`Pea.API.Ds4.Credentials`).** Implements `Pea.API.Credentials` for deployments behind a reverse proxy. When no credentials are configured, `resolve/0` returns `{:ok, nil}` and requests omit the `Authorization` header. `Inspect` hides the token value.
- **Error parsing (`Pea.API.Ds4.Errors`).** Implements `Pea.API.Errors` and exposes `context_limit/1` to extract non-negative `n_prompt_tokens` and `n_ctx` integers from `ds4-server` error bodies while letting HTTP status codes supply default error types (`400`/`404`/`409` → `:http`, `500` → `:server_error`, `503` → `:overloaded`).

## Try it

Requires Elixir 1.20 or later and Erlang/OTP 29 (verified on Elixir 1.20.4 and OTP 29).

### Install

Add `:pea` and `:pea_api_ds4` to your `mix.exs` dependencies:

```elixir
def deps do
  [
    {:pea, "~> 0.2.0"},
    {:pea_api_ds4, "~> 0.1.0"}
  ]
end
```

### Run the standalone offline example (no `ds4-server` needed)

From a checkout of this repository, run [examples/offline.exs](examples/offline.exs). It starts `Pea.API.LoopbackServer` with a sample `ds4-server` SSE stream, starts a Pea session configured with `Pea.API.Ds4`, sends a prompt, verifies the streamed text and usage counts, and stops the session—requiring no running inference server or credentials:

```sh
mix deps.get --check-locked
mix run examples/offline.exs
```

Expected output:

```text
A fold reduces a sequence into one value.
```

### Use with a live `ds4-server`

Start `ds4-server` using [ds4's setup instructions](https://github.com/antirez/ds4). Configure the endpoint globally in `config/runtime.exs` or per model:

```elixir
# config/runtime.exs
config :pea, Pea.API.Ds4, base_url: "http://127.0.0.1:8000"
```

```elixir
# Or per model in your application or IEx
model =
  Pea.Model.new(Pea.API.Ds4, "deepseek-v4-flash",
    base_url: "http://127.0.0.1:8000",
    max_tokens: 1024
  )

{:ok, session} =
  Pea.start_session(
    system: "Answer in one sentence.",
    model: model
  )

:ok = Pea.send(session, "What is a fold?")

# Prints one text chunk, not the complete response.
receive do
  {:pea_session, ^session, {:text_delta, _index, delta}} -> IO.write(delta)
end
```

If you put an authenticating proxy in front of `ds4-server`, pass credentials via `config :pea, Pea.API.Ds4, credentials: %Pea.API.Ds4.Credentials{token: "..."}` or via the model's `:credentials` option. See `Pea.API.Ds4` for the full option list and [How to run an agent session](https://hexdocs.pm/pea/how-to-run-an-agent-session.html) for handling the complete event stream.

### Run the test suite

From a checkout of this repository, run the offline suite or full quality gate:

```sh
mix test
mix check
```

- `mix test` runs 92 offline checks (86 tests and 6 doctests) covering `Pea.API.Provider.ConformanceTest`, loopback streaming, error classification, credentials redaction, and captured SSE fixtures—excluding the 4 live `:ds4` tests.
- `mix check` runs formatting (`format --check-formatted`), strict compilation (`compile --warnings-as-errors`), `credo --strict`, ExDoc (`docs --warnings-as-errors`), `mix test`, and Dialyzer.

To run the optional live server suite against a running `ds4-server`:

```sh
mix test --include ds4
PEA_DS4_BASE_URL=http://ds4.example.test:8000 mix test --include ds4
```

See [How to test ds4 and update response fixtures](guides/howtos/how-to-test-ds4.md) for server setup details and fixture recapture instructions.

## Guides

- [How to test ds4 and update response fixtures](guides/howtos/how-to-test-ds4.md)

## License and dependencies

The [MIT License](https://github.com/PASDSALT/pea_api_ds4/blob/v0.1.0/LICENSE) covers Pea.API.Ds4's original code, tests, examples, and documentation in this repository.

Mix fetches dependencies separately, each under its own license:

- **Runtime:** [pea](https://github.com/PASDSALT/pea) (MIT, `~> 0.2.0`), along with Pea's Hex dependencies.
- **Development and test:** [credo](https://hex.pm/packages/credo) (MIT), [dialyxir](https://hex.pm/packages/dialyxir) (Apache 2.0), and [ex_doc](https://hex.pm/packages/ex_doc) (Apache 2.0).
