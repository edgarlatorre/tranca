defmodule Tranca.Games do
  @moduledoc """
  The public API for managing Tranca game servers.

  Each game runs in its own supervised `Tranca.Games.Server` process,
  registered by game ID so players and LiveViews can interact with it.
  """

  import Ecto.Query

  alias Tranca.Game
  alias Tranca.Games.GamePlayer
  alias Tranca.Games.GameRecord
  alias Tranca.Games.GameRound
  alias Tranca.Games.Server
  alias Tranca.Games.Supervisor, as: GameSupervisor
  alias Tranca.Repo

  @doc """
  Starts a new game server with the given ID and player count.
  """
  @spec new_game(String.t(), Game.player_count()) :: DynamicSupervisor.on_start_child()
  def new_game(game_id, player_count) when player_count in [2, 4] do
    GameSupervisor.start_game(game_id, player_count)
  end

  @doc """
  Persists a new game record to the database.
  """
  @spec create_game_record(String.t(), Game.player_count(), integer()) ::
          {:ok, GameRecord.t()} | {:error, Ecto.Changeset.t()}
  def create_game_record(game_id, player_count, target_score \\ 3000) do
    %GameRecord{}
    |> GameRecord.changeset(%{
      game_id: game_id,
      status: "waiting",
      player_count: player_count,
      target_score: target_score
    })
    |> Repo.insert()
  end

  @doc """
  Persists a player joining a game.
  """
  @spec add_player_record(String.t(), String.t(), integer(), Game.Player.team()) ::
          {:ok, GamePlayer.t()} | {:error, Ecto.Changeset.t() | :game_not_found}
  def add_player_record(game_id, user_id, seat, team) when team in [:a, :b] do
    with {:ok, record} <- fetch_game_record(game_id) do
      %GamePlayer{}
      |> GamePlayer.changeset(%{
        game_id: record.id,
        user_id: user_id,
        seat: seat,
        team: to_string(team)
      })
      |> Repo.insert()
    end
  end

  @doc """
  Joins a user to the next available seat and team in a game.

  Also adds the player to the running game server and notifies the lobby.
  When the new player fills the last seat, the match starts automatically
  (see `start_game/1`).

  Joining is idempotent: a user who is already seated keeps their seat and
  gets the current game back, so the same user can never take two seats.
  Returns an error if the game is full or no longer waiting.
  """
  @spec join_game(String.t(), String.t()) ::
          {:ok, Game.t()} | {:error, atom()}
  def join_game(game_id, user_id) do
    with {:ok, record} <- fetch_game_record(game_id) do
      case get_player_record(game_id, user_id) do
        {:ok, _player} -> get_game(game_id)
        {:error, :player_not_found} -> seat_new_player(record, game_id, user_id)
      end
    end
  end

  defp seat_new_player(record, game_id, user_id) do
    with true <- record.status == "waiting",
         {:ok, open} <- open_seats(game_id),
         true <- open > 0,
         seat <- next_seat(record.id),
         team <- seat_team(seat),
         {:ok, _player} <- add_player_record(game_id, user_id, seat, team),
         {:ok, _game} <- add_player(game_id, user_id, seat, team) do
      result = start_when_full(game_id)
      # Notify after any auto-start so the lobby drops games that just filled.
      Phoenix.PubSub.broadcast(Tranca.PubSub, "lobby", :lobby_updated)
      result
    else
      false -> {:error, :game_full_or_started}
      error -> error
    end
  end

  # Starts the match once every seat is filled. If seats are still open
  # (or another join already started it), returns the current game.
  defp start_when_full(game_id) do
    case start_game(game_id) do
      {:ok, game} -> {:ok, game}
      {:error, _not_full_or_already_started} -> get_game(game_id)
    end
  end

  defp next_seat(record_id) do
    occupied =
      GamePlayer
      |> where(game_id: ^record_id)
      |> select([p], p.seat)
      |> Repo.all()

    Enum.find(0..3, fn seat -> seat not in occupied end) || 0
  end

  defp seat_team(seat) when rem(seat, 2) == 0, do: :a
  defp seat_team(_seat), do: :b

  @doc """
  Updates the persisted game status and winner.
  """
  @spec update_game_record(String.t(), keyword()) ::
          {:ok, GameRecord.t()} | {:error, Ecto.Changeset.t() | :game_not_found}
  def update_game_record(game_id, attrs) do
    with {:ok, record} <- fetch_game_record(game_id) do
      record
      |> GameRecord.changeset(Map.new(attrs))
      |> Repo.update()
    end
  end

  @doc """
  Persists the result of a finished round.
  """
  @spec save_round_result(String.t(), integer(), integer(), integer(), Game.Team.id() | nil) ::
          {:ok, GameRound.t()} | {:error, Ecto.Changeset.t() | :game_not_found}
  def save_round_result(game_id, round_number, team_a_score, team_b_score, winner) do
    with {:ok, record} <- fetch_game_record(game_id) do
      %GameRound{}
      |> GameRound.changeset(%{
        game_id: record.id,
        round_number: round_number,
        team_a_score: team_a_score,
        team_b_score: team_b_score,
        winner: winner && to_string(winner)
      })
      |> Repo.insert()
    end
  end

  @doc """
  Returns the persisted round results for a game, ordered by round number.
  """
  @spec list_rounds(String.t()) :: {:ok, [GameRound.t()]} | {:error, :game_not_found}
  def list_rounds(game_id) do
    with {:ok, record} <- fetch_game_record(game_id) do
      rounds =
        GameRound
        |> where(game_id: ^record.id)
        |> order_by(asc: :round_number)
        |> Repo.all()

      {:ok, rounds}
    end
  end

  @doc """
  Returns the persisted game record for the given game ID.
  """
  @spec get_game_record(String.t()) :: {:ok, GameRecord.t()} | {:error, :game_not_found}
  def get_game_record(game_id) do
    fetch_game_record(game_id)
  end

  @doc """
  Returns the persisted player record for a game and user.
  """
  @spec get_player_record(String.t(), String.t()) ::
          {:ok, GamePlayer.t()} | {:error, :player_not_found | :game_not_found}
  def get_player_record(game_id, user_id) do
    with {:ok, record} <- fetch_game_record(game_id) do
      GamePlayer
      |> where(game_id: ^record.id, user_id: ^user_id)
      |> Repo.one()
      |> case do
        nil -> {:error, :player_not_found}
        player -> {:ok, player}
      end
    end
  end

  @doc """
  Returns waiting game records preloaded with their players.
  """
  @spec list_waiting_games() :: [GameRecord.t()]
  def list_waiting_games do
    GameRecord
    |> where(status: "waiting")
    |> preload(:players)
    |> order_by(desc: :inserted_at)
    |> Repo.all()
  end

  @doc """
  Returns the number of open seats in a persisted game.
  """
  @spec open_seats(String.t()) :: {:ok, integer()} | {:error, :game_not_found}
  def open_seats(game_id) do
    with {:ok, record} <- fetch_game_record(game_id) do
      count = Repo.aggregate(where(GamePlayer, game_id: ^record.id), :count, :id)
      {:ok, record.player_count - count}
    end
  end

  defp fetch_game_record(game_id) do
    case Repo.get_by(GameRecord, game_id: game_id) do
      nil -> {:error, :game_not_found}
      record -> {:ok, record}
    end
  end

  @doc """
  Returns the current state of the game, or an error if it is not running.
  """
  @spec get_game(String.t()) :: {:ok, Game.t()} | {:error, :game_not_found}
  def get_game(game_id) do
    case Registry.lookup(Tranca.Games.Registry, game_id) do
      [{pid, _}] -> {:ok, Server.state(pid)}
      [] -> {:error, :game_not_found}
    end
  end

  @doc """
  Adds a player to the game.
  """
  @spec add_player(String.t(), String.t(), integer(), Game.Player.team()) ::
          {:ok, Game.t()} | {:error, atom()}
  def add_player(game_id, user_id, seat, team) do
    with {:ok, pid} <- via(game_id) do
      GenServer.call(pid, {:add_player, user_id, seat, team})
    end
  end

  @doc """
  Starts the game with a deterministic shuffle seed.
  """
  @spec start(String.t(), integer()) :: {:ok, Game.t()} | {:error, atom()}
  def start(game_id, seed) do
    with {:ok, pid} <- via(game_id) do
      GenServer.call(pid, {:start, seed})
    end
  end

  @doc """
  Starts a waiting game once it is full.

  Validates that the persisted game is still waiting and has no open seats,
  then transitions the running game server to the playing state and updates
  the database record.
  """
  @spec start_game(String.t()) :: {:ok, Game.t()} | {:error, atom()}
  def start_game(game_id) do
    with {:ok, record} <- fetch_game_record(game_id),
         true <- record.status == "waiting",
         {:ok, 0} <- open_seats(game_id),
         {:ok, game} <- start(game_id, generate_seed()),
         {:ok, _record} <- update_game_record(game_id, status: "playing") do
      {:ok, game}
    else
      false -> {:error, :game_already_started}
      {:ok, _open} -> {:error, :not_enough_players}
      error -> error
    end
  end

  defp generate_seed do
    :rand.uniform(1_000_000_000)
  end

  @doc """
  Draws the top card from the deck for the given player.
  """
  @spec draw_from_deck(String.t(), String.t()) :: {:ok, Game.t()} | {:error, atom()}
  def draw_from_deck(game_id, player_id) do
    with {:ok, pid} <- via(game_id) do
      GenServer.call(pid, {:draw_from_deck, player_id})
    end
  end

  @doc """
  Takes the whole discard pile for the given player, using its top card in
  a new meld or an existing team meld. See `Tranca.Game.take_discard_pile/3`.
  """
  @spec take_discard_pile(String.t(), String.t(), Game.discard_use()) ::
          {:ok, Game.t()} | {:error, atom()}
  def take_discard_pile(game_id, player_id, use) do
    with {:ok, pid} <- via(game_id) do
      GenServer.call(pid, {:take_discard_pile, player_id, use})
    end
  end

  @doc """
  Discards a card from the player's hand.
  """
  @spec discard(String.t(), String.t(), String.t()) :: {:ok, Game.t()} | {:error, atom()}
  def discard(game_id, player_id, card_id) do
    with {:ok, pid} <- via(game_id) do
      GenServer.call(pid, {:discard, player_id, card_id})
    end
  end

  @doc """
  Lays down a meld from the player's hand.
  """
  @spec meld(String.t(), String.t(), [String.t()]) :: {:ok, Game.t()} | {:error, atom()}
  def meld(game_id, player_id, card_ids) do
    with {:ok, pid} <- via(game_id) do
      GenServer.call(pid, {:meld, player_id, card_ids})
    end
  end

  @doc """
  Adds a card from the player's hand to an existing team meld.
  """
  @spec add_to_meld(String.t(), String.t(), integer(), String.t()) ::
          {:ok, Game.t()} | {:error, atom()}
  def add_to_meld(game_id, player_id, meld_index, card_id) do
    with {:ok, pid} <- via(game_id) do
      GenServer.call(pid, {:add_to_meld, player_id, meld_index, card_id})
    end
  end

  @doc """
  Places a red 3 from the player's hand in their team's meld area.
  """
  @spec place_red_three(String.t(), String.t(), String.t()) ::
          {:ok, Game.t()} | {:error, atom()}
  def place_red_three(game_id, player_id, card_id) do
    with {:ok, pid} <- via(game_id) do
      GenServer.call(pid, {:place_red_three, player_id, card_id})
    end
  end

  @doc """
  Re-adds a player to an in-progress game using their persisted seat and team.
  """
  @spec rejoin_player(String.t(), String.t(), integer(), Game.Player.team()) ::
          {:ok, Game.t()} | {:error, atom()}
  def rejoin_player(game_id, user_id, seat, team) do
    with {:ok, pid} <- via(game_id) do
      GenServer.call(pid, {:rejoin_player, user_id, seat, team})
    end
  end

  @doc """
  Replaces a joker in one of the team's melds with a natural card from the
  player's hand.
  """
  @spec replace_joker(String.t(), String.t(), integer(), String.t()) ::
          {:ok, Game.t()} | {:error, atom()}
  def replace_joker(game_id, player_id, meld_index, card_id) do
    with {:ok, pid} <- via(game_id) do
      GenServer.call(pid, {:replace_joker, player_id, meld_index, card_id})
    end
  end

  @doc """
  Scores the current hand and updates team totals.
  """
  @spec score_round(String.t()) :: {:ok, Game.t()} | {:error, atom()}
  def score_round(game_id) do
    with {:ok, pid} <- via(game_id) do
      GenServer.call(pid, :score_round)
    end
  end

  defp via(game_id) do
    GameSupervisor.lookup(game_id)
  end
end
