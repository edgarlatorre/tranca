defmodule Tranca.GameHelpers do
  @moduledoc """
  Helpers for putting a game into a known state in tests: a player's
  hand, a team's melds, or the state held by a running game server.
  """

  alias Tranca.Game

  @doc """
  Replaces a player's hand.
  """
  @spec put_hand(Game.t(), String.t(), list()) :: Game.t()
  def put_hand(%Game{} = game, player_id, hand) do
    players =
      Enum.map(game.players, fn
        %{id: ^player_id} = player -> %{player | hand: hand}
        player -> player
      end)

    %{game | players: players}
  end

  @doc """
  Replaces a team's melds. The team's first-meld flag follows: set when
  there are melds, unset when there are none.
  """
  @spec put_melds(Game.t(), :a | :b, list()) :: Game.t()
  def put_melds(%Game{} = game, team, melds) do
    teams =
      Map.update!(game.teams, team, &%{&1 | melds: melds, first_meld_done: melds != []})

    %{game | teams: teams}
  end

  @doc """
  Changes the game held by the running server for `game_id`, without
  broadcasting. `fun` gets the current game and returns the new one.
  """
  @spec update_server_game(String.t(), (Game.t() -> Game.t())) :: :ok
  def update_server_game(game_id, fun) do
    {:ok, pid} = Tranca.Games.Supervisor.lookup(game_id)
    :sys.replace_state(pid, fn state -> %{state | game: fun.(state.game)} end)
    :ok
  end
end
