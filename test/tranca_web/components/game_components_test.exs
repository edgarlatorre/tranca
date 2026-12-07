defmodule TrancaWeb.GameComponentsTest do
  @moduledoc false
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest
  import Tranca.Factory

  alias TrancaWeb.GameComponents

  @base %{
    deck_count: 74,
    discard_top: nil,
    discard_count: 0,
    morto_counts: [11, 11],
    on_draw_deck: "draw_deck",
    on_take_discard: "take_discard"
  }

  defp render_table(assigns) do
    html = render_component(&GameComponents.game_table/1, Map.merge(@base, assigns))
    LazyHTML.from_fragment(html)
  end

  defp count(doc, selector), do: doc |> LazyHTML.query(selector) |> Enum.count()
  defp text(doc, selector), do: doc |> LazyHTML.query(selector) |> LazyHTML.text()

  describe "game_table/1" do
    test "shows the deck as a face-down card without its card count" do
      doc = render_table(%{deck_count: 74})

      assert count(doc, "#draw-deck[phx-click='draw_deck'] .card-back") == 1
      assert count(doc, "#draw-deck .card-back.pile-deep") == 1
      assert String.trim(text(doc, "#draw-deck")) == "Deck"

      refute doc |> LazyHTML.query("#draw-deck") |> LazyHTML.attribute("aria-label") |> hd() =~
               ~r/\d/
    end

    test "shows the discard pile's top card without the pile's card count" do
      doc =
        render_table(%{
          discard_top: build(:card, rank: :seven, suit: :hearts),
          discard_count: 12
        })

      assert count(doc, "#discard-top") == 1
      refute text(doc, "#take-discard") =~ "12"

      refute doc |> LazyHTML.query("#take-discard") |> LazyHTML.attribute("aria-label") |> hd() =~
               ~r/\d/
    end

    test "shows an empty slot when the deck is empty" do
      doc = render_table(%{deck_count: 0})

      assert count(doc, "#draw-deck .card-back") == 0
      assert count(doc, "#draw-deck .border-dashed") == 1
    end

    test "shows the top discard card face up" do
      doc =
        render_table(%{discard_top: build(:card, rank: :queen, suit: :hearts), discard_count: 3})

      assert count(doc, "#take-discard[phx-click='take_discard'] #discard-top") == 1
      assert text(doc, "#discard-top") =~ "Q"
      assert text(doc, "#discard-top") =~ "♥"
      assert count(doc, "#take-discard[disabled]") == 0
    end

    test "shows an empty slot when the discard pile is empty" do
      doc = render_table(%{})

      assert count(doc, "#discard-top") == 0
      assert count(doc, "#take-discard .border-dashed") == 1
    end

    test "disables a blocked discard pile" do
      doc =
        render_table(%{
          discard_top: build(:card, rank: :three, suit: :spades),
          discard_count: 1,
          discard_disabled: true
        })

      assert count(doc, "#take-discard[disabled]") == 1
      assert count(doc, "#discard-top.opacity-50") == 1
    end

    test "shows the two morto piles face down and crossed" do
      doc = render_table(%{morto_counts: [11, 11]})

      assert count(doc, "#morto-indicator .card-back") == 2
      assert count(doc, "#morto-pile-0.rotate-90") == 0
      assert count(doc, "#morto-pile-1.rotate-90") == 1
      assert String.trim(text(doc, "#morto-indicator")) == "Morto"
      assert count(doc, "#morto-indicator [id^='morto-taken-']") == 0
    end

    test "shows the remaining morto and which team took the other" do
      doc = render_table(%{morto_counts: [11], mortos_taken_by: [:b]})

      assert count(doc, "#morto-indicator .card-back") == 1
      assert count(doc, "#morto-pile-0") == 1
      refute text(doc, "#morto-indicator") =~ "pile"
      assert text(doc, "#morto-taken-b") =~ "Taken · Team B"
    end

    test "shows an empty spot when both mortos are taken" do
      doc = render_table(%{morto_counts: [], mortos_taken_by: [:a, :b]})

      assert count(doc, "#morto-indicator .card-back") == 0
      assert text(doc, "#morto-taken-a") =~ "Team A"
      assert text(doc, "#morto-taken-b") =~ "Team B"
    end
  end

  describe "table_seat/1" do
    defp render_seat(hand) do
      player = %Tranca.Game.Player{id: "player-1", seat: 1, team: :b, hand: hand}

      html = render_component(&GameComponents.table_seat/1, player: player, position: :top)
      LazyHTML.from_fragment(html)
    end

    test "shows the hand as a capped fan of card backs without a card count" do
      doc = render_seat(build_list(11, :card))

      assert count(doc, "#seat-1-hand .card-back") == 6
      assert String.trim(text(doc, "#seat-1-hand")) == ""
      refute text(doc, "#seat-1") =~ "11"
      assert text(doc, "#seat-1") =~ "Seat 2"
    end

    test "shows one card back per card in a small hand" do
      doc = render_seat(build_list(2, :card))

      assert count(doc, "#seat-1-hand .card-back") == 2
      assert String.trim(text(doc, "#seat-1-hand")) == ""
    end
  end
end
