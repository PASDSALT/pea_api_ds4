defmodule Pea.API.Ds4.CredentialsTest do
  @moduledoc """
  No credentials is a success. The server itself reads no auth header, so a token
  here is for a proxy in front of it. The resolver's branches are asserted in
  `Pea.API.CredentialsTest`.
  """

  use ExUnit.Case, async: true

  alias Pea.API.Ds4.Credentials

  doctest Pea.API.Ds4.Credentials

  describe "resolve/0" do
    test "returns nil when credentials are not configured" do
      assert {:ok, nil} = Credentials.resolve()
    end
  end

  describe "the struct" do
    test "inspect/1 renders no field at all" do
      credentials = %Credentials{token: "secret-token"}

      assert inspect(credentials) == "#Pea.API.Ds4.Credentials<...>"
      refute inspect(credentials, limit: :infinity) =~ "secret-token"
    end
  end
end
