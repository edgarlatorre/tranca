defmodule TrancaWeb.PlayerHelpers do
  @moduledoc """
  Gives tests readable names for logged-in players.

  Games identify a player by their account (see
  `Tranca.Accounts.Scope.user_key/1`). `player_key("player-1")` finds or
  creates the account `player-1@example.com` and returns its key, so a test
  can seat "player-1" in a game and log in as "player-1" with
  `log_in_player/2`. The database is rolled back after each test, so a name
  maps to one account within a test.
  """

  import Tranca.AccountsFixtures

  alias Tranca.Accounts
  alias Tranca.Accounts.Scope

  @doc """
  Returns the game key of the account for `name`, creating it if needed.
  """
  @spec player_key(String.t()) :: String.t()
  def player_key(name), do: name |> player_user() |> Scope.for_user() |> Scope.user_key()

  @doc """
  Returns the account for `name`, creating it if needed.
  """
  @spec player_user(String.t()) :: Accounts.User.t()
  def player_user(name) do
    email = "#{name}@example.com"
    Accounts.get_user_by_email(email) || user_fixture(%{email: email})
  end

  @doc """
  Logs in the account for `name` on `conn`.
  """
  @spec log_in_player(Plug.Conn.t(), String.t()) :: Plug.Conn.t()
  def log_in_player(conn, name), do: TrancaWeb.ConnCase.log_in_user(conn, player_user(name))

  @doc """
  Logs in the account with the given game key (a seated player's
  `user_id`) on `conn`.
  """
  @spec log_in_player_key(Plug.Conn.t(), String.t()) :: Plug.Conn.t()
  def log_in_player_key(conn, key) do
    TrancaWeb.ConnCase.log_in_user(conn, Accounts.get_user!(String.to_integer(key)))
  end
end
