defmodule Tranca.Game.MeldTest do
  @moduledoc false
  use ExUnit.Case, async: true

  import Tranca.Factory

  alias Tranca.Game.Meld

  describe "valid?/1" do
    test "returns true for three natural cards of the same rank" do
      meld =
        Meld.new([
          build(:card, id: "1", rank: :four, suit: :hearts),
          build(:card, id: "2", rank: :four, suit: :diamonds),
          build(:card, id: "3", rank: :four, suit: :spades)
        ])

      assert Meld.valid?(meld)
    end

    test "returns true for a meld with wildcards" do
      meld =
        Meld.new([
          build(:card, id: "1", rank: :four, suit: :hearts),
          build(:card, id: "2", rank: :four, suit: :diamonds),
          build(:card, id: "3", rank: :two, suit: :spades)
        ])

      assert Meld.valid?(meld)
    end

    test "returns false for fewer than three cards" do
      meld =
        Meld.new([
          build(:card, id: "1", rank: :four, suit: :hearts),
          build(:card, id: "2", rank: :four, suit: :diamonds)
        ])

      refute Meld.valid?(meld)
    end

    test "returns false for mixed ranks" do
      meld =
        Meld.new([
          build(:card, id: "1", rank: :four, suit: :hearts),
          build(:card, id: "2", rank: :four, suit: :diamonds),
          build(:card, id: "3", rank: :eight, suit: :spades)
        ])

      refute Meld.valid?(meld)
    end

    test "returns false for only wildcards" do
      meld =
        Meld.new([
          build(:card, id: "1", rank: :two, suit: :hearts),
          build(:joker, id: "2"),
          build(:card, id: "3", rank: :two, suit: :spades)
        ])

      refute Meld.valid?(meld)
    end

    test "returns false when wildcards exceed natural cards" do
      meld =
        Meld.new([
          build(:card, id: "1", rank: :four, suit: :hearts),
          build(:card, id: "2", rank: :two, suit: :diamonds),
          build(:joker, id: "3")
        ])

      refute Meld.valid?(meld)
    end

    test "returns true when wildcards equal natural cards" do
      meld =
        Meld.new([
          build(:card, id: "1", rank: :four, suit: :hearts),
          build(:card, id: "2", rank: :four, suit: :diamonds),
          build(:card, id: "3", rank: :two, suit: :spades),
          build(:joker, id: "4")
        ])

      assert Meld.valid?(meld)
    end
  end

  describe "rank/1" do
    test "returns the natural rank of the meld" do
      meld =
        Meld.new([
          build(:card, id: "1", rank: :four, suit: :hearts),
          build(:card, id: "2", rank: :four, suit: :diamonds),
          build(:card, id: "3", rank: :two, suit: :spades)
        ])

      assert Meld.rank(meld) == :four
    end

    test "returns nil for a meld with only wildcards" do
      meld =
        Meld.new([
          build(:card, id: "1", rank: :two, suit: :hearts),
          build(:joker, id: "2")
        ])

      assert Meld.rank(meld) == nil
    end
  end

  describe "natural_cards/1 and wildcards/1" do
    test "split cards correctly" do
      natural = build(:card, id: "1", rank: :four, suit: :hearts)
      wildcard = build(:card, id: "2", rank: :two, suit: :spades)
      meld = Meld.new([natural, wildcard])

      assert Meld.natural_cards(meld) == [natural]
      assert Meld.wildcards(meld) == [wildcard]
    end
  end

  describe "points/1" do
    test "sums card values in the meld" do
      meld =
        Meld.new([
          build(:card, rank: :ace, suit: :hearts),
          build(:card, rank: :ace, suit: :diamonds),
          build(:card, rank: :two, suit: :spades)
        ])

      # Aces are worth 10 and a 2 is worth 20.
      assert Meld.points(meld) == 40
    end
  end

  describe "canastra classification" do
    test "classifies seven natural cards as canastra limpa" do
      meld = build(:canastra)

      assert meld.type == :limpa
      assert Meld.canastra?(meld)
      assert Meld.valid?(meld)
    end

    test "classifies seven cards with a wildcard as canastra suja" do
      meld = build(:canastra, type: :suja)

      assert meld.type == :suja
      assert Meld.canastra?(meld)
      assert Meld.valid?(meld)
    end

    test "classifies six natural cards as normal" do
      cards =
        for suit <- [:hearts, :diamonds, :spades, :clubs, :hearts, :diamonds] do
          build(:card, rank: :four, suit: suit)
        end

      meld = build(:meld, cards: cards)

      assert meld.type == :normal
      refute Meld.canastra?(meld)
      assert Meld.valid?(meld)
    end

    test "does not classify invalid seven-card melds as canastra" do
      cards = [
        build(:card, id: "1", rank: :four, suit: :hearts),
        build(:card, id: "2", rank: :four, suit: :diamonds),
        build(:card, id: "3", rank: :four, suit: :spades),
        build(:card, id: "4", rank: :four, suit: :clubs),
        build(:card, id: "5", rank: :eight, suit: :hearts),
        build(:card, id: "6", rank: :eight, suit: :diamonds),
        build(:card, id: "7", rank: :eight, suit: :spades)
      ]

      meld = Meld.new(cards)

      assert meld.type == :normal
      refute Meld.canastra?(meld)
      refute Meld.valid?(meld)
    end
  end

  describe "set ranks" do
    defp set_of(rank, wildcards \\ []) do
      naturals =
        for suit <- [:hearts, :diamonds, :spades], do: build(:card, rank: rank, suit: suit)

      Meld.new(naturals ++ wildcards)
    end

    test "allows sets of aces and 4s" do
      assert Meld.validate(set_of(:ace)) == :ok
      assert Meld.validate(set_of(:four)) == :ok
      assert Meld.kind(set_of(:ace)) == :set
    end

    test "allows wildcards in ace and 4 sets" do
      meld =
        Meld.new([
          build(:card, rank: :ace, suit: :hearts),
          build(:card, rank: :ace, suit: :spades),
          build(:card, id: "w", rank: :two, suit: :clubs)
        ])

      assert Meld.validate(meld) == :ok
    end

    test "rejects sets of any other rank with a specific error" do
      for rank <- [:three, :five, :six, :seven, :eight, :nine, :ten, :jack, :queen, :king] do
        assert Meld.validate(set_of(rank)) == {:error, :same_rank_meld_not_allowed}
        assert Meld.kind(set_of(rank)) == nil
        refute Meld.valid?(set_of(rank))
      end
    end

    test "rejects other-rank sets that include wildcards" do
      meld = set_of(:king, [build(:joker)])

      assert Meld.validate(meld) == {:error, :same_rank_meld_not_allowed}
    end

    test "returns :invalid_meld for melds that are invalid for other reasons" do
      too_small =
        Meld.new([
          build(:card, id: "k1", rank: :king, suit: :hearts),
          build(:card, rank: :king, suit: :spades)
        ])

      too_wild =
        Meld.new([
          build(:card, id: "k1", rank: :king, suit: :hearts),
          build(:card, id: "w1", rank: :two, suit: :clubs),
          build(:joker, id: "w2")
        ])

      assert Meld.validate(too_small) == {:error, :invalid_meld}
      assert Meld.validate(too_wild) == {:error, :invalid_meld}
    end
  end

  describe "sequences" do
    defp c(id, rank, suit), do: build(:card, id: id, rank: rank, suit: suit)

    test "accepts a same-suit run of natural cards" do
      meld = Meld.new([c("1", :four, :hearts), c("2", :five, :hearts), c("3", :six, :hearts)])

      assert Meld.valid?(meld)
      assert Meld.kind(meld) == :sequence
      assert Meld.rank(meld) == nil
    end

    test "accepts a 2 filling a gap in a sequence" do
      meld = Meld.new([c("4", :four, :hearts), c("6", :six, :hearts), c("w", :two, :clubs)])

      assert Meld.valid?(meld)
      assert Enum.map(meld.cards, & &1.id) == ["4", "w", "6"]
    end

    test "accepts a joker filling a gap in a sequence" do
      meld = Meld.new([c("w", :joker, nil), c("4", :four, :hearts), c("6", :six, :hearts)])

      assert Meld.valid?(meld)
      assert Enum.map(meld.cards, & &1.id) == ["4", "w", "6"]
    end

    test "accepts a wildcard extending the end of a sequence" do
      meld = Meld.new([c("w", :two, :clubs), c("5", :five, :spades), c("6", :six, :spades)])

      assert Meld.valid?(meld)
      assert Enum.map(meld.cards, & &1.id) == ["5", "6", "w"]
    end

    test "extends below when the run already ends at the ace" do
      meld = Meld.new([c("w", :two, :clubs), c("k", :king, :spades), c("a", :ace, :spades)])

      assert Meld.valid?(meld)
      assert Enum.map(meld.cards, & &1.id) == ["w", "k", "a"]
    end

    test "accepts the ace low or high" do
      assert Meld.valid?(
               Meld.new([c("a", :ace, :clubs), c("w", :two, :clubs), c("3", :three, :clubs)])
             )

      assert Meld.valid?(
               Meld.new([c("q", :queen, :clubs), c("k", :king, :clubs), c("a", :ace, :clubs)])
             )
    end

    test "rejects a run that wraps around the ace" do
      refute Meld.valid?(
               Meld.new([c("k", :king, :clubs), c("a", :ace, :clubs), c("3", :three, :clubs)])
             )
    end

    test "rejects mixed suits" do
      refute Meld.valid?(
               Meld.new([c("4", :four, :hearts), c("5", :five, :spades), c("6", :six, :hearts)])
             )
    end

    test "rejects gaps larger than the available wildcards" do
      refute Meld.valid?(
               Meld.new([c("4", :four, :hearts), c("7", :seven, :hearts), c("w", :two, :clubs)])
             )
    end

    test "rejects duplicate ranks" do
      refute Meld.valid?(
               Meld.new([c("1", :four, :hearts), c("2", :four, :hearts), c("5", :five, :hearts)])
             )
    end

    test "rejects more wildcards than natural cards" do
      refute Meld.valid?(
               Meld.new([c("4", :four, :hearts), c("w1", :two, :clubs), c("w2", :joker, nil)])
             )
    end

    test "classifies seven-card sequences as canastras" do
      naturals =
        for {rank, i} <- Enum.with_index([:four, :five, :six, :seven, :eight, :nine, :ten]) do
          c("n#{i}", rank, :diamonds)
        end

      assert Meld.new(naturals).type == :limpa

      suja = naturals |> List.replace_at(3, c("w", :two, :clubs)) |> Meld.new()
      assert Meld.valid?(suja)
      assert suja.type == :suja
    end
  end
end
