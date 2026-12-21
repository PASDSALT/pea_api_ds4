defmodule Pea.API.Ds4 do
  @moduledoc """
  Runs Pea sessions against a local `ds4-server` over its `/v1/messages` endpoint.

  Implements `Pea.API.Provider` with provider name `"ds4"`. Credentials are optional.

  ```elixir
  # With ds4-server running at http://127.0.0.1:8000
  model = Pea.Model.new(Pea.API.Ds4, "deepseek-v4-flash")
  context = Pea.API.Context.new(messages: [Pea.Message.user("What is a fold?")])
  {:ok, message} = Pea.API.collect(context, model)
  ```

  The request body sends the model id unchanged.

  ## Options

  Read from the model's `opts`, on top of the options `Pea.Model` lists:

    * `:base_url` - server address. Defaults to `config :pea, Pea.API.Ds4, base_url:`,
      then `"http://127.0.0.1:8000"`.
    * `:credentials` - a `Pea.API.Ds4.Credentials` holding a bearer token for a proxy
      in front of the server. Defaults to `config :pea, Pea.API.Ds4, credentials:`,
      then `nil`.
    * `:receive_timeout` - milliseconds to wait for each response chunk. Defaults to
      `Pea.Config.receive_timeout/0` (`60_000` unless configured otherwise).
    * `:pool_timeout` - milliseconds to wait for a pool connection. Defaults to
      `Pea.Config.pool_timeout/0` (`5_000` unless configured otherwise).
    * `:request_id_header` - response header name containing the request id. Defaults
      to application configuration, then `nil`. The model option overrides configuration.
    * `:extra_body` - string-keyed map merged into the request body last, overriding
      generated fields (for example `think` or `min_p`). Defaults to `%{}`.

  ## Response

  Requests omit the `anthropic-version` header. Request ids are `nil` unless
  `:request_id_header` is configured for a proxy in front of the server.

  ## Errors

  HTTP status codes set the default error type via `Pea.API.Ds4.Errors`. An error body
  carrying non-negative integer `n_prompt_tokens` and `n_ctx` fields overrides the type
  with `:context_overflow` and adds both fields to `error.detail`.

  ## Usage

  The checked-in captures report prompt tokens under `cache_write` and `0` under
  `input`. Pea preserves the counts the server sends without remapping them.
  """

  # Default to the local server. Model options can select another endpoint.
  # No request-id header is configured by default.
  use Pea.API.Messages,
    name: "ds4",
    base_url: "http://127.0.0.1:8000"

  alias Pea.API.Ds4.Errors

  # Captured errors use invalid_request_error. Non-negative integer n_prompt_tokens
  # and n_ctx fields identify context overflow, regardless of status or code.
  @impl Pea.API.Provider
  def http_error(status, headers, body) do
    error = super(status, headers, body)

    case Errors.context_limit(body) do
      nil -> error
      limit -> %{error | type: :context_overflow, detail: Map.merge(error.detail, limit)}
    end
  end
end
