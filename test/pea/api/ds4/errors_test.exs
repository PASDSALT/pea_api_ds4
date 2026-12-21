defmodule Pea.API.Ds4.ErrorsTest do
  @moduledoc """
  Every mapping here is backed by a body a `ds4-server` sent on 2026-09-11.
  """

  use ExUnit.Case, async: true

  alias Pea.API.Ds4
  alias Pea.API.Ds4.Errors

  doctest Pea.API.Ds4.Errors

  @bad_json "test/fixtures/ds4_error_400_bad_json.json"
  @context_length "test/fixtures/ds4_error_400_context_length.json"

  # {fixture, status, error type, what provoked it}
  @captured [
    {@bad_json, 400, :http, "a body that is not JSON"},
    {@context_length, 400, :context_overflow, "a 400,005-token prompt against --ctx 131072"}
  ]

  describe "parse/1" do
    test "maps every captured body's type to nil" do
      for {path, _status, _type, _cause} <- @captured do
        %{"error" => %{"type" => type}} = path |> File.read!() |> JSON.decode!()
        assert Errors.parse(type) == nil
      end
    end

    test "maps an unrecognised type to nil" do
      assert Errors.parse("some_future_error") == nil
    end
  end

  describe "context_limit/1" do
    test "reads the two counts off the overflow body" do
      assert Errors.context_limit(File.read!(@context_length)) ==
               %{n_prompt_tokens: 400_005, n_ctx: 131_072}
    end

    test "declines the plain error body" do
      assert Errors.context_limit(File.read!(@bad_json)) == nil
    end

    test "declines counts that are not integers" do
      body = ~s({"error":{"type":"invalid_request_error","n_prompt_tokens":"5000","n_ctx":4096}})

      assert Errors.context_limit(body) == nil
    end

    test "declines negative counts" do
      body = ~s({"error":{"type":"invalid_request_error","n_prompt_tokens":-1,"n_ctx":4096}})

      assert Errors.context_limit(body) == nil
    end
  end

  describe "as Pea.API.Ds4.http_error/3 uses it" do
    test "every captured body carries the type, the code, the status and its message" do
      for {path, status, type, _cause} <- @captured do
        body = File.read!(path)
        error = Ds4.http_error(status, [], body)
        %{"error" => %{"message" => message}} = JSON.decode!(body)

        assert error.type == type
        assert error.status == status
        assert error.provider_code == "invalid_request_error"
        assert error.message == message
        assert error.detail.body_bytes == byte_size(body)
      end
    end

    test "only the overflow body is a context overflow" do
      assert Ds4.http_error(400, [], File.read!(@bad_json)).type == :http

      error = Ds4.http_error(400, [], File.read!(@context_length))
      assert error.type == :context_overflow
      assert error.detail.n_prompt_tokens == 400_005
      assert error.detail.n_ctx == 131_072
    end

    test "a body that is not JSON falls back to the status with no code" do
      error = Ds4.http_error(502, [], "<html>gateway</html>")

      assert error.type == :server_error
      assert error.provider_code == nil
      assert error.message == "ds4 returned HTTP 502"
    end

    test "a plain body takes its type from the status" do
      body = File.read!(@bad_json)

      for {status, type} <- [
            {400, :http},
            {404, :http},
            {409, :http},
            {500, :server_error},
            {503, :overloaded}
          ] do
        error = Ds4.http_error(status, [], body)

        assert error.type == type
        assert error.provider_code == "invalid_request_error"
      end
    end
  end
end
