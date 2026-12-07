defmodule Tranca.Factory do
  @moduledoc """
  ExMachina factories for the game structs used in tests.

  Import it in a test module and build what you need:

      card = build(:card, rank: :seven, suit: :hearts)
      joker = build(:joker)
      meld = build(:meld, cards: [card | build_list(2, :card, rank: :seven)])
      suja = build(:canastra, rank: :ace, type: :suja)
      game = build(:started_game, player_count: 4)

  Cards get a unique id and their real deck value (see
  `Tranca.Game.Card.default_value/1`) unless given; pass `id:` when a test
  refers to a card by id, and `value:` when a test depends on an unusual
  value.
  """

  use ExMachina

  alias Tranca.Game
  alias Tranca.Game.Card
  alias Tranca.Game.Meld

  @suits [:hearts, :diamonds, :spades, :clubs]

  @doc """
  A card. Defaults to the 4 of hearts; a joker has no suit.
  """
  def card_factory(attrs) do
    rank = Map.get(attrs, :rank, :four)
    suit = Map.get(attrs, :suit, if(rank == :joker, do: nil, else: :hearts))

    %Card{
      id: sequence(:card_id, &"card-#{&1}"),
      rank: rank,
      suit: suit,
      value: Card.default_value(rank),
      wildcard: Card.wildcard?(rank)
    }
    |> merge_attributes(attrs)
    |> evaluate_lazy_attributes()
  end

  @doc """
  A joker.
  """
  def joker_factory(attrs), do: card_factory(Map.put(attrs, :rank, :joker))

  @doc """
  A meld of the given `cards`, classified by `Tranca.Game.Meld.new/1`.
  Defaults to a set of three 4s.
  """
  def meld_factory(attrs) do
    cards =
      Map.get_lazy(attrs, :cards, fn ->
        for suit <- [:hearts, :diamonds, :spades], do: build(:card, rank: :four, suit: suit)
      end)

    Meld.new(cards)
  end

  @doc """
  A seven-card set (a canastra) of the given `rank` (default 4s).

  `type: :limpa` (the default) uses seven natural cards; `type: :suja`
  uses six natural cards and a 2 as a wildcard.
  """
  def canastra_factory(attrs) do
    rank = Map.get(attrs, :rank, :four)

    {natural_count, wildcards} =
      case Map.get(attrs, :type, :limpa) do
        :limpa -> {7, []}
        :suja -> {6, [build(:card, rank: :two, suit: :spades)]}
      end

    naturals =
      @suits
      |> Stream.cycle()
      |> Enum.take(natural_count)
      |> Enum.map(&build(:card, rank: rank, suit: &1))

    Meld.new(naturals ++ wildcards)
  end

  @doc """
  A game waiting to start, with every seat filled. Seats alternate
  between teams `:a` and `:b`, and seat `n` belongs to `"user-n+1"`, so
  player ids are `"player-0"`, `"player-1"`, and so on.

  Options: `id` (default `"game-1"`) and `player_count` (2 or 4).
  """
  def game_factory(attrs) do
    player_count = Map.get(attrs, :player_count, 2)
    game = Game.new(Map.get(attrs, :id, "game-1"), player_count)

    Enum.reduce(0..(player_count - 1), game, fn seat, game ->
      team = if rem(seat, 2) == 0, do: :a, else: :b
      {:ok, game} = Game.add_player(game, "user-#{seat + 1}", seat, team)
      game
    end)
  end

  @doc """
  A started game: cards dealt, morto piles and discard pile laid out,
  seat 0's turn. Takes the `game` options plus `seed` (default 42) for
  the deterministic shuffle.
  """
  def started_game_factory(attrs) do
    {:ok, game} =
      attrs
      |> Map.drop([:seed])
      |> game_factory()
      |> Game.start(Map.get(attrs, :seed, 42))

    game
  end
end
