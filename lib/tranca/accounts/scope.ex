defmodule Tranca.Accounts.Scope do
  @moduledoc """
  Defines the scope of the caller to be used throughout the app.

  The `Tranca.Accounts.Scope` allows public interfaces to receive
  information about the caller, such as if the call is initiated from an
  end-user, and if so, which user. Additionally, such a scope can carry fields
  such as "super user" or other privileges for use in authorization checks,
  or to ensure specific code paths can only be accessed for a given scope.

  It is useful for logging as well as for scoping pubsub subscriptions and
  broadcasts when a caller subscribes to an interface or performs a particular
  action.

  Feel free to extend the fields on this struct to fit the needs of
  growing application requirements.
  """

  alias Tranca.Accounts.User

  @type t :: %__MODULE__{user: User.t() | nil}

  defstruct user: nil

  @doc """
  Creates a scope for the given user.

  Returns nil if no user is given.
  """
  def for_user(%User{} = user) do
    %__MODULE__{user: user}
  end

  def for_user(nil), do: nil

  @doc """
  Returns the string that identifies the scope's user as a player in
  games (`Tranca.Game.Player.user_id` and `game_players.user_id`), or nil
  when there is no logged-in user.
  """
  @spec user_key(t() | nil) :: String.t() | nil
  def user_key(%__MODULE__{user: %User{id: id}}), do: to_string(id)
  def user_key(_scope), do: nil
end
