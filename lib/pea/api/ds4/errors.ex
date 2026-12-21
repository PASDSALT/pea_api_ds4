defmodule Pea.API.Ds4.Errors do
  @moduledoc """
  Reads context-limit fields from `ds4-server` error responses.

  Implements `Pea.API.Errors`. `parse/1` returns `nil` for every code, so `Pea.API.Ds4`
  uses the HTTP status for its default error type. Non-negative integer context-limit
  fields override that default with `:context_overflow`, including on HTTP 400 responses.

  A plain error body carries one error type:

  ```json
  {"error": {"message": "unknown endpoint", "type": "invalid_request_error"}}
  ```

  A context-overflow body adds `n_prompt_tokens` and `n_ctx`:

  ```json
  {
    "type": "error",
    "error": {
      "type": "invalid_request_error",
      "message": "Prompt has 5000 tokens, but the configured context size is 4096 tokens",
      "n_prompt_tokens": 5000,
      "n_ctx": 4096
    }
  }
  ```

  ## HTTP status defaults

  | `type` | status | `t:Pea.Error.type/0` |
  |---|---|---|
  | `invalid_request_error` | 400, 404, 409 | `:http` |
  | `invalid_request_error` | 500 | `:server_error` |
  | `invalid_request_error` | 503 | `:overloaded` |
  """

  # Captured errors use invalid_request_error. parse/1 leaves classification
  # to the HTTP status and the provider's context-limit check.
  @behaviour Pea.API.Errors

  @doc """
  Always returns `nil` so HTTP status defaults and `context_limit/1` classify errors.

  ## Examples

      iex> Pea.API.Ds4.Errors.parse("invalid_request_error")
      nil
  """
  @impl true
  @spec parse(String.t() | nil) :: Pea.Error.provider_type() | nil
  def parse(_raw), do: nil

  @typedoc """
  The two token-count fields on a context-overflow body.
  """
  @type context_limit :: %{n_prompt_tokens: non_neg_integer(), n_ctx: non_neg_integer()}

  @doc """
  Returns the non-negative integer `n_prompt_tokens` and `n_ctx` fields from the
  nested `error` object, or `nil` for invalid JSON, missing fields, or invalid values.

  ## Examples

      iex> body = ~s({"type":"error","error":{"type":"invalid_request_error","message":"Prompt has 5000 tokens, but the configured context size is 4096 tokens","n_prompt_tokens":5000,"n_ctx":4096}})
      iex> Pea.API.Ds4.Errors.context_limit(body)
      %{n_prompt_tokens: 5000, n_ctx: 4096}

      iex> Pea.API.Ds4.Errors.context_limit(~s({"error":{"message":"unknown endpoint","type":"invalid_request_error"}}))
      nil

      iex> Pea.API.Ds4.Errors.context_limit("<html>")
      nil
  """
  @spec context_limit(binary()) :: context_limit() | nil
  def context_limit(body) when is_binary(body) do
    case JSON.decode(body) do
      {:ok, %{"error" => %{"n_prompt_tokens" => prompt, "n_ctx" => ctx}}}
      when is_integer(prompt) and prompt >= 0 and is_integer(ctx) and ctx >= 0 ->
        %{n_prompt_tokens: prompt, n_ctx: ctx}

      _other ->
        nil
    end
  end
end
