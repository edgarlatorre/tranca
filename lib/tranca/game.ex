defmodule Tranca.Game do
  @moduledoc """
  The pure data model and rule engine for Tranca com morto.

  A `Tranca.Game` struct holds the complete state of a match. All game
  actions return a new struct (or an error tuple), keeping the engine
  free of side effects and easy to test.
  """

  alias Tranca.Game.Card
  alias Tranca.Game.Meld
  alias Tranca.Game.Player
  alias Tranca.Game.Team

  @type status :: :waiting | :playing | :finished
  @type player_count :: 2 | 4

  @type t :: %__MODULE__{
          id: String.t(),
          status: status(),
          player_count: player_count(),
          players: [Player.t()],
          teams: %{a: Team.t(), b: Team.t()},
          deck: [Card.t()],
          morto: [Card.t()],
          morto_taken_by: Team.id() | nil,
          discard_pile: [Card.t()],
          turn: integer(),
          drawn_this_turn: boolean(),
          round: integer(),
          target_score: integer(),
          winner: Team.id() | nil
        }

  defstruct [
    :id,
    :status,
    :player_count,
    :players,
    :teams,
    :deck,
    :morto,
    :morto_taken_by,
    :discard_pile,
    :turn,
    :drawn_this_turn,
    :round,
    :target_score,
    :winner
  ]

  @doc """
  Creates a new game in the `:waiting` state.

  `player_count` must be 2 or 4. The game is initialized with empty
  players, teams, and piles. Cards are not dealt until the game starts.
  """
  @spec new(String.t(), player_count()) :: t()
  def new(id, player_count) when player_count in [2, 4] do
    %__MODULE__{
      id: id,
      status: :waiting,
      player_count: player_count,
      players: [],
      teams: %{a: Team.new(:a), b: Team.new(:b)},
      deck: [],
      morto: [],
      morto_taken_by: nil,
      discard_pile: [],
      turn: 0,
      drawn_this_turn: false,
      round: 1,
      target_score: 3000,
      winner: nil
    }
  end

  @doc """
  Adds a player to the game while it is in the `:waiting` state.

  The seat must be unique and within the valid range for the game's
  player count. The team must be `:a` or `:b`.
  """
  @spec add_player(t(), String.t(), String.t() | nil, Player.team()) ::
          {:ok, t()} | {:error, atom()}
  def add_player(%__MODULE__{status: :waiting} = game, user_id, seat, team)
      when is_integer(seat) and seat >= 0 and seat < game.player_count and
             team in [:a, :b] do
    if Enum.any?(game.players, &(&1.seat == seat)) do
      {:error, :seat_taken}
    else
      player = Player.new("player-#{seat}", user_id, seat, team)

      teams =
        Map.update!(game.teams, team, fn team_struct ->
          Team.add_player(team_struct, player.id)
        end)

      {:ok, %{game | players: game.players ++ [player], teams: teams}}
    end
  end

  def add_player(%__MODULE__{status: :waiting}, _user_id, _seat, _team),
    do: {:error, :invalid_seat_or_team}

  def add_player(%__MODULE__{}, _user_id, _seat, _team),
    do: {:error, :game_already_started}

  @doc """
  Starts the game, dealing cards and creating the morto and discard pile.

  Requires the correct number of players and a seed for deterministic
  shuffling. Returns an error if the game is not in the `:waiting` state
  or does not have the expected number of players.
  """
  @spec start(t(), integer()) :: {:ok, t()} | {:error, atom()}
  def start(%__MODULE__{status: :waiting} = game, seed)
      when is_integer(seed) and length(game.players) == game.player_count do
    shuffled = Card.deck() |> Card.shuffle(seed)

    {players, remaining} = deal_players(shuffled, game.players, [])
    {morto, [discard_top | deck]} = Enum.split(remaining, 11)

    {:ok,
     %{
       game
       | status: :playing,
         players: players,
         morto: morto,
         deck: deck,
         discard_pile: [discard_top],
         turn: 0,
         drawn_this_turn: false
     }}
  end

  def start(%__MODULE__{status: :waiting}, _seed),
    do: {:error, :not_enough_players}

  def start(%__MODULE__{}, _seed),
    do: {:error, :game_already_started}

  @doc """
  Returns the player whose turn it currently is.
  """
  @spec current_player(t()) :: Player.t() | nil
  def current_player(%__MODULE__{players: players, turn: turn}) do
    Enum.at(players, turn)
  end

  @doc """
  Marks the game as finished and records the winning team.
  """
  @spec finish(t(), Team.id()) :: t()
  def finish(%__MODULE__{status: :playing} = game, winner) when winner in [:a, :b] do
    %{game | status: :finished, winner: winner}
  end

  @doc """
  Applies a -100 point penalty for each black 3 remaining in players' hands.

  Penalties are applied per team.
  """
  @spec apply_black_three_penalties(t()) :: t()
  def apply_black_three_penalties(%__MODULE__{} = game) do
    teams =
      Map.new(game.teams, fn {team_id, team} ->
        penalty = black_three_penalty(game, team_id)
        {team_id, %{team | score: team.score + penalty}}
      end)

    %{game | teams: teams}
  end

  @doc """
  Applies a +100 point bonus for each red 3 on the table, whether placed on
  its own or inside a meld.

  Bonuses are applied per team.
  """
  @spec apply_red_three_bonus(t()) :: t()
  def apply_red_three_bonus(%__MODULE__{} = game) do
    teams =
      Map.new(game.teams, fn {team_id, team} ->
        bonus = red_three_bonus(team)
        {team_id, %{team | score: team.score + bonus}}
      end)

    %{game | teams: teams}
  end

  @doc """
  Returns a breakdown of the current hand's scoring per team.

  Useful for displaying a round-end summary before applying the scores.
  """
  @spec round_breakdown(t()) :: %{Team.id() => map()}
  def round_breakdown(%__MODULE__{} = game) do
    Map.new(game.teams, fn {team_id, team} ->
      meld_points = Enum.reduce(team.melds, 0, &(&2 + Meld.points(&1)))

      canastra_bonus =
        Enum.reduce(team.melds, 0, fn meld, acc ->
          case meld.type do
            :limpa -> acc + 500
            :suja -> acc + 300
            :normal -> acc
          end
        end)

      red_three_bonus = red_three_bonus(team)
      black_three_penalty = black_three_penalty(game, team_id)

      {team_id,
       %{
         meld_points: meld_points,
         canastra_bonus: canastra_bonus,
         red_three_bonus: red_three_bonus,
         black_three_penalty: black_three_penalty,
         round_total: meld_points + canastra_bonus + red_three_bonus + black_three_penalty
       }}
    end)
  end

  @doc """
  Scores the current hand and updates each team's total score.

  Includes meld card values, canastra bonuses, red 3 bonuses, and black 3
  penalties. If a team reaches the target score, the game is finished.
  """
  @spec score_round(t()) :: t()
  def score_round(%__MODULE__{} = game) do
    game = apply_black_three_penalties(game) |> apply_red_three_bonus()

    teams =
      Map.new(game.teams, fn {team_id, team} ->
        round_score = team_round_score(game, team_id)
        {team_id, %{team | score: team.score + round_score}}
      end)

    game = %{game | teams: teams}

    case match_winner(game) do
      {:ok, winner} -> finish(game, winner)
      :none -> game
    end
  end

  @doc """
  Returns the team ID that has reached the target score, or :none.
  """
  @spec match_winner(t()) :: {:ok, Team.id()} | :none
  def match_winner(%__MODULE__{target_score: target_score, teams: teams}) do
    teams
    |> Enum.find(fn {_id, team} -> team.score >= target_score end)
    |> case do
      {team_id, _team} -> {:ok, team_id}
      nil -> :none
    end
  end

  @doc """
  Gives the morto cards to the appropriate player on the going-out player's team.

  In a 2-player game the morto goes to the same player. In a 4-player game it
  goes to the teammate (partner). Returns an error if the morto is empty.
  """
  @spec pickup_morto(t(), String.t()) :: {:ok, t()} | {:error, atom()}
  def pickup_morto(%__MODULE__{morto: []}, _player_id), do: {:error, :empty_morto}

  def pickup_morto(%__MODULE__{} = game, player_id) do
    current_player = Enum.find(game.players, &(&1.id == player_id))

    if current_player do
      target_id = morto_target_id(game, current_player)

      game =
        game
        |> give_cards_to_player(target_id, game.morto)
        |> Map.put(:morto, [])
        |> Map.put(:morto_taken_by, current_player.team)

      {:ok, game}
    else
      {:error, :player_not_found}
    end
  end

  @doc """
  Draws the top card from the deck for the given player.
  """
  @spec draw_from_deck(t(), String.t()) :: {:ok, t()} | {:error, atom()}
  def draw_from_deck(%__MODULE__{status: :playing} = game, player_id) do
    with :ok <- validate_turn(game, player_id),
         :ok <- validate_not_drawn(game),
         {card, deck} <- List.pop_at(game.deck, 0) do
      if card do
        game = give_card_to_player(game, player_id, card)
        {:ok, %{game | deck: deck, drawn_this_turn: true}}
      else
        {:error, :empty_deck}
      end
    end
  end

  def draw_from_deck(%__MODULE__{}, _player_id),
    do: {:error, :game_not_playing}

  @typedoc """
  How the top card of the discard pile is used when taking the pile:
  melded with cards from the player's hand, or added to one of the
  team's existing melds (by index).
  """
  @type discard_use :: {:new_meld, [String.t()]} | {:add_to_meld, non_neg_integer()}

  @doc """
  Takes the whole discard pile as the player's draw for the turn.

  The top card must be used straight away, as given by `use`:

    * `{:new_meld, hand_card_ids}` lays down a new meld made of the top
      card and the given cards from the player's hand, or
    * `{:add_to_meld, meld_index}` adds the top card to one of the team's
      existing melds.

  The resulting meld must be valid (see `Tranca.Game.Meld.validate/1`).
  Every other card in the pile goes to the player's hand, leaving the
  discard pile empty. Nothing changes if the top card can't be used.

  Taking the pile is blocked when the top card is a black three.
  """
  @spec take_discard_pile(t(), String.t(), discard_use()) :: {:ok, t()} | {:error, atom()}
  def take_discard_pile(%__MODULE__{status: :playing} = game, player_id, use) do
    with :ok <- validate_turn(game, player_id),
         :ok <- validate_not_drawn(game),
         :ok <- validate_discard_not_blocked(game),
         [top | rest] <- game.discard_pile,
         {:ok, game} <- meld_discard_top(game, player_id, top, use) do
      game =
        game
        |> give_cards_to_player(player_id, rest)
        |> Map.merge(%{discard_pile: [], drawn_this_turn: true})

      {:ok, game}
    else
      [] -> {:error, :empty_discard_pile}
      error -> error
    end
  end

  def take_discard_pile(%__MODULE__{}, _player_id, _use),
    do: {:error, :game_not_playing}

  defp meld_discard_top(game, player_id, top, {:new_meld, card_ids}) when is_list(card_ids) do
    current_player = Enum.at(game.players, game.turn)

    with {:ok, cards, hand} <- remove_cards_from_hand(game, player_id, card_ids),
         meld = Meld.new([top | cards]),
         :ok <- Meld.validate(meld) do
      game =
        game
        |> update_player_hand(player_id, hand)
        |> add_meld_to_team(current_player.team, meld)

      {:ok, game}
    end
  end

  defp meld_discard_top(game, _player_id, top, {:add_to_meld, meld_index})
       when is_integer(meld_index) do
    current_player = Enum.at(game.players, game.turn)
    team = Map.fetch!(game.teams, current_player.team)

    with %Meld{} = meld <- meld_index >= 0 && Enum.at(team.melds, meld_index),
         updated_meld = Meld.new(meld.cards ++ [top]),
         :ok <- Meld.validate(updated_meld) do
      {:ok, update_meld(game, current_player.team, meld_index, updated_meld)}
    else
      falsy when falsy in [nil, false] -> {:error, :invalid_meld_index}
      error -> error
    end
  end

  defp meld_discard_top(_game, _player_id, _top, _use), do: {:error, :invalid_discard_use}

  @doc """
  Discards a card from the player's hand to the discard pile.

  Ends the player's turn and advances to the next player.
  """
  @spec discard(t(), String.t(), String.t()) :: {:ok, t()} | {:error, atom()}
  def discard(%__MODULE__{status: :playing} = game, player_id, card_id) do
    with :ok <- validate_turn(game, player_id),
         :ok <- validate_drawn(game),
         {:ok, card, hand} <- remove_card_from_hand(game, player_id, card_id) do
      game =
        game
        |> update_player_hand(player_id, hand)
        |> add_card_to_discard(card)
        |> advance_turn()

      game = %{game | drawn_this_turn: false}

      if hand == [] and team_has_canastra?(game, player_id) do
        case pickup_morto(game, player_id) do
          {:ok, game} -> {:ok, game}
          {:error, _} -> {:ok, game}
        end
      else
        {:ok, game}
      end
    end
  end

  def discard(%__MODULE__{}, _player_id, _card_id),
    do: {:error, :game_not_playing}

  @doc """
  Lays down a meld from the player's hand to their team's meld area.

  The selected cards must form a valid meld (see `Tranca.Game.Meld.validate/1`):
  a set of aces or 4s, or a same-suit sequence. Sets of any other rank are
  rejected with `:same_rank_meld_not_allowed`.
  """
  @spec meld(t(), String.t(), [String.t()]) :: {:ok, t()} | {:error, atom()}
  def meld(%__MODULE__{status: :playing} = game, player_id, card_ids)
      when is_list(card_ids) do
    with :ok <- validate_turn(game, player_id),
         :ok <- validate_drawn(game),
         {:ok, cards, hand} <- remove_cards_from_hand(game, player_id, card_ids),
         meld = Meld.new(cards),
         :ok <- Meld.validate(meld) do
      current_player = Enum.at(game.players, game.turn)

      game =
        game
        |> update_player_hand(player_id, hand)
        |> add_meld_to_team(current_player.team, meld)

      {:ok, game}
    end
  end

  def meld(%__MODULE__{}, _player_id, _card_ids),
    do: {:error, :game_not_playing}

  @doc """
  Places a single red 3 from the player's hand in their team's meld area.

  The player must have drawn for the turn. The red 3 is kept apart from the
  team's melds and earns the usual +100 bonus at the end of the round. The
  player then draws a replacement card from the deck (no replacement when
  the deck is empty). Any other card is rejected with `:not_a_red_three`.
  """
  @spec place_red_three(t(), String.t(), String.t()) :: {:ok, t()} | {:error, atom()}
  def place_red_three(%__MODULE__{status: :playing} = game, player_id, card_id) do
    with :ok <- validate_turn(game, player_id),
         :ok <- validate_drawn(game),
         {:ok, card, hand} <- remove_card_from_hand(game, player_id, card_id),
         true <- Card.red_three?(card) || {:error, :not_a_red_three} do
      current_player = Enum.at(game.players, game.turn)

      teams =
        Map.update!(game.teams, current_player.team, fn team ->
          %{team | red_threes: team.red_threes ++ [card]}
        end)

      game = update_player_hand(%{game | teams: teams}, player_id, hand)

      case game.deck do
        [replacement | deck] ->
          {:ok, %{give_card_to_player(game, player_id, replacement) | deck: deck}}

        [] ->
          {:ok, game}
      end
    end
  end

  def place_red_three(%__MODULE__{}, _player_id, _card_id),
    do: {:error, :game_not_playing}

  @doc """
  Adds a card from the player's hand to one of their team's existing melds.

  The card must keep the meld valid (see `Tranca.Game.Meld.validate/1`). The team's first-meld flag must already be set.
  """
  @spec add_to_meld(t(), String.t(), integer(), String.t()) :: {:ok, t()} | {:error, atom()}
  def add_to_meld(%__MODULE__{status: :playing} = game, player_id, meld_index, card_id) do
    with :ok <- validate_turn(game, player_id),
         :ok <- validate_drawn(game),
         current_player = Enum.at(game.players, game.turn),
         team when not is_nil(team) <- Map.get(game.teams, current_player.team),
         meld when not is_nil(meld) <- Enum.at(team.melds, meld_index),
         true <- team.first_meld_done,
         {:ok, card, hand} <- remove_card_from_hand(game, player_id, card_id),
         updated_meld = Meld.new(meld.cards ++ [card]),
         :ok <- Meld.validate(updated_meld) do
      game =
        game
        |> update_player_hand(player_id, hand)
        |> update_meld(current_player.team, meld_index, updated_meld)

      {:ok, game}
    else
      nil -> {:error, :invalid_meld_index}
      false -> {:error, :invalid_meld}
      error -> error
    end
  end

  def add_to_meld(%__MODULE__{}, _player_id, _meld_index, _card_id),
    do: {:error, :game_not_playing}

  @doc """
  Re-adds a player to a game in progress, restoring their seat and team.

  Used when a player refreshes the page and the running game server no
  longer holds their state. The seat must not already be occupied.
  """
  @spec rejoin_player(t(), String.t(), integer(), Player.team()) ::
          {:ok, t()} | {:error, atom()}
  def rejoin_player(%__MODULE__{status: :playing} = game, user_id, seat, team)
      when is_integer(seat) and seat >= 0 and seat < game.player_count and
             team in [:a, :b] do
    if Enum.any?(game.players, &(&1.seat == seat)) do
      {:error, :seat_taken}
    else
      player = Player.new("player-#{seat}", user_id, seat, team)
      teams = Map.update!(game.teams, team, &Team.add_player(&1, player.id))

      {:ok, %{game | players: game.players ++ [player], teams: teams}}
    end
  end

  def rejoin_player(%__MODULE__{status: :playing}, _user_id, _seat, _team),
    do: {:error, :invalid_seat_or_team}

  def rejoin_player(%__MODULE__{}, _user_id, _seat, _team),
    do: {:error, :game_not_playing}

  @doc """
  Replaces a joker in one of the team's melds with a natural card from the
  player's hand.

  The meld must contain at least one wildcard, and the natural card must fit
  in its place: match the rank of a set, or the suit and a missing position
  of a sequence. The replaced wildcard is returned to the player's hand.
  """
  @spec replace_joker(t(), String.t(), integer(), String.t()) :: {:ok, t()} | {:error, atom()}
  def replace_joker(%__MODULE__{status: :playing} = game, player_id, meld_index, card_id) do
    with :ok <- validate_turn(game, player_id),
         :ok <- validate_drawn(game),
         current_player = Enum.at(game.players, game.turn),
         team when not is_nil(team) <- Map.get(game.teams, current_player.team),
         meld when not is_nil(meld) <- Enum.at(team.melds, meld_index),
         {:ok, joker, _natural_card, updated_meld} <-
           perform_joker_replace(meld, card_id, game, player_id),
         true <- Meld.valid?(updated_meld) do
      updated_hand = give_joker_to_player(game, player_id, joker)

      teams =
        Map.update!(game.teams, current_player.team, fn team ->
          melds = List.replace_at(team.melds, meld_index, updated_meld)
          %{team | melds: melds}
        end)

      {:ok, %{game | players: updated_hand, teams: teams}}
    else
      nil -> {:error, :invalid_meld_index}
      false -> {:error, :invalid_meld}
      error -> error
    end
  end

  def replace_joker(%__MODULE__{}, _player_id, _meld_index, _card_id),
    do: {:error, :game_not_playing}

  defp perform_joker_replace(meld, card_id, game, player_id) do
    case Enum.split_with(meld.cards, &Card.wildcard?/1) do
      {[], _naturals} ->
        {:error, :no_joker_in_meld}

      {jokers, naturals} ->
        player = Enum.find(game.players, &(&1.id == player_id))
        [joker | rest_jokers] = jokers

        with [_ | _] <- naturals,
             %Card{} = natural_card <- Enum.find(player.hand, &(&1.id == card_id)),
             false <- Card.wildcard?(natural_card),
             updated_cards = [natural_card | naturals] ++ rest_jokers,
             kind when not is_nil(kind) <- Meld.kind(updated_cards) do
          {:ok, joker, natural_card, Meld.new(updated_cards)}
        else
          _ -> {:error, :invalid_replacement_card}
        end
    end
  end

  defp give_joker_to_player(game, player_id, joker) do
    Enum.map(game.players, fn player ->
      if player.id == player_id do
        %{player | hand: player.hand ++ [joker]}
      else
        player
      end
    end)
  end

  defp validate_turn(game, player_id) do
    current_player = Enum.at(game.players, game.turn)

    if current_player && current_player.id == player_id do
      :ok
    else
      {:error, :not_your_turn}
    end
  end

  defp validate_not_drawn(%__MODULE__{drawn_this_turn: false}), do: :ok
  defp validate_not_drawn(%__MODULE__{}), do: {:error, :already_drew}

  defp validate_drawn(%__MODULE__{drawn_this_turn: true}), do: :ok
  defp validate_drawn(%__MODULE__{}), do: {:error, :must_draw_first}

  defp black_three_penalty(game, team_id) do
    game.players
    |> Enum.filter(&(&1.team == team_id))
    |> Enum.flat_map(&Player.black_threes/1)
    |> Enum.reduce(0, fn _, acc -> acc - 100 end)
  end

  defp team_has_canastra?(game, player_id) do
    player = Enum.find(game.players, &(&1.id == player_id))

    if player do
      team = game.teams[player.team]
      Enum.any?(team.melds, &Meld.canastra?/1)
    else
      false
    end
  end

  defp red_three_bonus(team) do
    melded = Enum.flat_map(team.melds, &Meld.red_threes/1)
    100 * (length(melded) + length(team.red_threes))
  end

  defp team_round_score(game, team_id) do
    team = game.teams[team_id]

    meld_points = Enum.reduce(team.melds, 0, &(&2 + Meld.points(&1)))

    canastra_bonus =
      Enum.reduce(team.melds, 0, fn meld, acc ->
        case meld.type do
          :limpa -> acc + 500
          :suja -> acc + 300
          :normal -> acc
        end
      end)

    meld_points + canastra_bonus
  end

  defp validate_discard_not_blocked(%__MODULE__{discard_pile: [top | _]}) do
    if Card.black_three?(top) do
      {:error, :discard_blocked_by_black_three}
    else
      :ok
    end
  end

  defp validate_discard_not_blocked(%__MODULE__{}), do: :ok

  defp give_card_to_player(game, player_id, card) do
    give_cards_to_player(game, player_id, [card])
  end

  defp give_cards_to_player(game, player_id, cards) do
    players =
      Enum.map(game.players, fn player ->
        if player.id == player_id do
          %{player | hand: player.hand ++ cards}
        else
          player
        end
      end)

    %{game | players: players}
  end

  defp morto_target_id(game, current_player) do
    if game.player_count == 2 do
      current_player.id
    else
      teammate =
        Enum.find(game.players, fn player ->
          player.team == current_player.team and player.id != current_player.id
        end)

      if teammate, do: teammate.id, else: current_player.id
    end
  end

  defp remove_card_from_hand(game, player_id, card_id) do
    case remove_cards_from_hand(game, player_id, [card_id]) do
      {:ok, [card], hand} -> {:ok, card, hand}
      error -> error
    end
  end

  defp remove_cards_from_hand(game, player_id, card_ids) do
    player = Enum.at(game.players, game.turn)

    if player && player.id == player_id do
      {removed, remaining} = Enum.split_with(player.hand, &(&1.id in card_ids))

      if length(removed) == length(card_ids) and unique_ids?(removed, card_ids) do
        {:ok, removed, remaining}
      else
        {:error, :card_not_in_hand}
      end
    else
      {:error, :not_your_turn}
    end
  end

  defp unique_ids?(cards, card_ids) do
    ids = Enum.map(cards, & &1.id)
    length(ids) == length(Enum.uniq(ids)) and length(ids) == length(card_ids)
  end

  defp update_player_hand(game, player_id, hand) do
    players =
      Enum.map(game.players, fn player ->
        if player.id == player_id do
          %{player | hand: hand}
        else
          player
        end
      end)

    %{game | players: players}
  end

  defp add_card_to_discard(game, card) do
    %{game | discard_pile: [card | game.discard_pile]}
  end

  defp add_meld_to_team(game, team_id, meld) do
    teams =
      Map.update!(game.teams, team_id, fn team ->
        %{team | melds: team.melds ++ [meld], first_meld_done: true}
      end)

    %{game | teams: teams}
  end

  defp update_meld(game, team_id, meld_index, meld) do
    teams =
      Map.update!(game.teams, team_id, fn team ->
        %{team | melds: List.replace_at(team.melds, meld_index, meld)}
      end)

    %{game | teams: teams}
  end

  defp advance_turn(game) do
    %{game | turn: rem(game.turn + 1, game.player_count)}
  end

  defp deal_players(cards, [], dealt_players), do: {Enum.reverse(dealt_players), cards}

  defp deal_players(cards, [player | rest], dealt_players) do
    {hand, remaining} = Enum.split(cards, 11)
    deal_players(remaining, rest, [%{player | hand: hand} | dealt_players])
  end
end
