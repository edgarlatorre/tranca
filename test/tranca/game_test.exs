defmodule Tranca.GameTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Tranca.Game
  alias Tranca.Game.Card
  alias Tranca.Game.Meld
  alias Tranca.Game.Team

  describe "new/2" do
    test "creates a 2-player game with the correct defaults" do
      game = Game.new("game-1", 2)

      assert game.id == "game-1"
      assert game.status == :waiting
      assert game.player_count == 2
      assert game.players == []
      assert game.teams == %{a: Team.new(:a), b: Team.new(:b)}
      assert game.deck == []
      assert game.morto == []
      assert game.discard_pile == []
      assert game.turn == 0
      refute game.drawn_this_turn
      assert game.round == 1
      assert game.target_score == 3000
      assert game.winner == nil
    end

    test "creates a 4-player game" do
      game = Game.new("game-1", 4)
      assert game.player_count == 4
    end

    test "rejects invalid player counts" do
      assert_raise FunctionClauseError, fn ->
        Game.new("game-1", 3)
      end
    end
  end

  describe "add_player/4" do
    test "adds a player to the game" do
      game = Game.new("game-1", 2)
      assert {:ok, game} = Game.add_player(game, "user-1", 0, :a)

      assert length(game.players) == 1
      assert hd(game.players).seat == 0
      assert hd(game.players).team == :a
      assert game.teams.a.player_ids == ["player-0"]
    end

    test "rejects duplicate seats" do
      game = Game.new("game-1", 2)
      {:ok, game} = Game.add_player(game, "user-1", 0, :a)
      assert {:error, :seat_taken} = Game.add_player(game, "user-2", 0, :b)
    end

    test "rejects invalid seats" do
      game = Game.new("game-1", 2)
      assert {:error, :invalid_seat_or_team} = Game.add_player(game, "user-1", 2, :a)
      assert {:error, :invalid_seat_or_team} = Game.add_player(game, "user-1", 0, :c)
    end

    test "rejects players after the game has started" do
      game = Game.new("game-1", 2)
      {:ok, game} = Game.add_player(game, "user-1", 0, :a)
      {:ok, game} = Game.add_player(game, "user-2", 1, :b)
      {:ok, game} = Game.start(game, 42)

      assert {:error, :game_already_started} = Game.add_player(game, "user-3", 0, :a)
    end
  end

  describe "start/2" do
    test "deals 11 cards to each player" do
      game =
        Game.new("game-1", 2)
        |> add_players([{"user-1", 0, :a}, {"user-2", 1, :b}])

      assert {:ok, game} = Game.start(game, 42)
      assert game.status == :playing

      for player <- game.players do
        assert length(player.hand) == 11
      end
    end

    test "creates an 11-card morto" do
      game =
        Game.new("game-1", 2)
        |> add_players([{"user-1", 0, :a}, {"user-2", 1, :b}])

      assert {:ok, game} = Game.start(game, 42)
      assert length(game.morto) == 11
    end

    test "starts the discard pile with one card" do
      game =
        Game.new("game-1", 2)
        |> add_players([{"user-1", 0, :a}, {"user-2", 1, :b}])

      assert {:ok, game} = Game.start(game, 42)
      assert length(game.discard_pile) == 1
    end

    test "leaves the remaining cards in the deck" do
      game =
        Game.new("game-1", 2)
        |> add_players([{"user-1", 0, :a}, {"user-2", 1, :b}])

      assert {:ok, game} = Game.start(game, 42)
      # 108 cards - 22 dealt - 11 morto - 1 discard = 74
      assert length(game.deck) == 74
    end

    test "deals different hands to each player" do
      game =
        Game.new("game-1", 2)
        |> add_players([{"user-1", 0, :a}, {"user-2", 1, :b}])

      assert {:ok, game} = Game.start(game, 42)
      [player_0, player_1] = Enum.sort_by(game.players, & &1.seat)
      refute player_0.hand == player_1.hand
    end

    test "rejects starting with too few players" do
      game = Game.new("game-1", 2)
      {:ok, game} = Game.add_player(game, "user-1", 0, :a)

      assert {:error, :not_enough_players} = Game.start(game, 42)
    end

    test "rejects starting an already started game" do
      game =
        Game.new("game-1", 2)
        |> add_players([{"user-1", 0, :a}, {"user-2", 1, :b}])

      {:ok, game} = Game.start(game, 42)
      assert {:error, :game_already_started} = Game.start(game, 42)
    end
  end

  describe "draw_from_deck/2" do
    test "gives the top deck card to the current player" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      deck_top = hd(game.deck)

      assert {:ok, game} = Game.draw_from_deck(game, current_player.id)

      current_player = Enum.at(game.players, game.turn)
      assert deck_top in current_player.hand
      assert length(game.deck) == 73
      assert game.drawn_this_turn
    end

    test "rejects drawing out of turn" do
      game = started_game()
      other_player = Enum.at(game.players, 1)

      assert {:error, :not_your_turn} = Game.draw_from_deck(game, other_player.id)
    end

    test "rejects drawing twice in one turn" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      {:ok, game} = Game.draw_from_deck(game, current_player.id)
      assert {:error, :already_drew} = Game.draw_from_deck(game, current_player.id)
    end

    test "rejects drawing when the game has not started" do
      game = Game.new("game-1", 2)
      assert {:error, :game_not_playing} = Game.draw_from_deck(game, "player-0")
    end
  end

  describe "take_discard_pile/3" do
    setup do
      %{
        top: Card.new("top", :seven, :hearts, 5),
        rest: [Card.new("r1", :king, :clubs, 10), Card.new("r2", :four, :spades, 5)],
        h5: Card.new("h5", :five, :hearts, 5),
        h6: Card.new("h6", :six, :hearts, 5),
        other: Card.new("other", :queen, :diamonds, 10)
      }
    end

    test "melds the top card with hand cards and takes the rest of the pile", c do
      {game, player} = discard_game([c.h5, c.h6, c.other], [c.top | c.rest])

      assert {:ok, game} =
               Game.take_discard_pile(game, player.id, {:new_meld, [c.h5.id, c.h6.id]})

      assert [meld] = game.teams.a.melds
      assert Enum.map(meld.cards, & &1.id) == ["h5", "h6", "top"]
      assert game.teams.a.first_meld_done
      assert hand_of(game, player.id) == [c.other | c.rest]
      assert game.discard_pile == []
      assert game.drawn_this_turn
    end

    test "adds the top card to an existing team meld and takes the rest", c do
      meld = Meld.new([Card.new("m4", :four, :hearts, 5), c.h5, c.h6])
      {game, player} = discard_game([c.other], [c.top | c.rest], [meld])

      assert {:ok, game} = Game.take_discard_pile(game, player.id, {:add_to_meld, 0})

      assert [meld] = game.teams.a.melds
      assert Enum.map(meld.cards, & &1.id) == ["m4", "h5", "h6", "top"]
      assert hand_of(game, player.id) == [c.other | c.rest]
      assert game.discard_pile == []
      assert game.drawn_this_turn
    end

    test "works when the top card is the only card in the pile", c do
      {game, player} = discard_game([c.h5, c.h6], [c.top])

      assert {:ok, game} =
               Game.take_discard_pile(game, player.id, {:new_meld, [c.h5.id, c.h6.id]})

      assert hand_of(game, player.id) == []
      assert game.discard_pile == []
    end

    test "rejects a new meld the top card doesn't fit", c do
      {game, player} = discard_game([c.h5, c.other], [c.top | c.rest])

      assert {:error, :invalid_meld} =
               Game.take_discard_pile(game, player.id, {:new_meld, [c.h5.id, c.other.id]})
    end

    test "rejects a new meld with too few hand cards", c do
      {game, player} = discard_game([c.h6], [c.top | c.rest])

      assert {:error, :invalid_meld} =
               Game.take_discard_pile(game, player.id, {:new_meld, [c.h6.id]})

      assert {:error, :invalid_meld} = Game.take_discard_pile(game, player.id, {:new_meld, []})
    end

    test "rejects a same-rank set other than aces or 4s", c do
      sevens = [Card.new("s1", :seven, :clubs, 5), Card.new("s2", :seven, :spades, 5)]
      {game, player} = discard_game(sevens, [c.top | c.rest])

      assert {:error, :same_rank_meld_not_allowed} =
               Game.take_discard_pile(game, player.id, {:new_meld, ["s1", "s2"]})
    end

    test "rejects hand cards the player doesn't hold", c do
      {game, player} = discard_game([c.h5], [c.top | c.rest])

      assert {:error, :card_not_in_hand} =
               Game.take_discard_pile(game, player.id, {:new_meld, [c.h5.id, "missing"]})
    end

    test "rejects adding the top card to a meld it doesn't fit", c do
      meld =
        Meld.new([
          Card.new("a1", :ace, :hearts, 20),
          Card.new("a2", :ace, :spades, 20),
          Card.new("a3", :ace, :clubs, 20)
        ])

      {game, player} = discard_game([c.other], [c.top | c.rest], [meld])

      assert {:error, :invalid_meld} = Game.take_discard_pile(game, player.id, {:add_to_meld, 0})
    end

    test "rejects a meld index the team doesn't have", c do
      {game, player} = discard_game([c.other], [c.top | c.rest])

      assert {:error, :invalid_meld_index} =
               Game.take_discard_pile(game, player.id, {:add_to_meld, 0})

      assert {:error, :invalid_meld_index} =
               Game.take_discard_pile(game, player.id, {:add_to_meld, -1})
    end

    test "rejects an unknown way of using the top card", c do
      {game, player} = discard_game([c.h5, c.h6], [c.top | c.rest])

      assert {:error, :invalid_discard_use} =
               Game.take_discard_pile(game, player.id, {:add_to_meld, "0"})
    end

    test "rejects taking the pile when a black three is on top", c do
      black_three = Card.new("b3", :three, :spades, 5)
      {game, player} = discard_game([c.h5, c.h6], [black_three | c.rest])

      assert {:error, :discard_blocked_by_black_three} =
               Game.take_discard_pile(game, player.id, {:new_meld, [c.h5.id, c.h6.id]})
    end

    test "allows drawing from the deck when the discard pile is blocked" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      black_three = Card.new("x", :three, :spades, 5)
      game = %{game | discard_pile: [black_three]}

      assert {:ok, game} = Game.draw_from_deck(game, current_player.id)
      assert game.drawn_this_turn
    end

    test "rejects taking the pile after drawing", c do
      {game, player} = discard_game([c.h5, c.h6], [c.top | c.rest])
      {:ok, game} = Game.draw_from_deck(game, player.id)

      assert {:error, :already_drew} =
               Game.take_discard_pile(game, player.id, {:new_meld, [c.h5.id, c.h6.id]})
    end

    test "rejects taking the pile out of turn", c do
      {game, _player} = discard_game([c.h5, c.h6], [c.top | c.rest])
      other_player = Enum.at(game.players, 1)

      assert {:error, :not_your_turn} =
               Game.take_discard_pile(game, other_player.id, {:new_meld, [c.h5.id, c.h6.id]})
    end

    test "rejects taking the pile when the game has not started" do
      game = Game.new("game-1", 2)

      assert {:error, :game_not_playing} =
               Game.take_discard_pile(game, "player-0", {:add_to_meld, 0})
    end

    test "rejects taking an empty discard pile", c do
      {game, player} = discard_game([c.h5, c.h6], [])

      assert {:error, :empty_discard_pile} =
               Game.take_discard_pile(game, player.id, {:new_meld, [c.h5.id, c.h6.id]})
    end
  end

  describe "discard/3" do
    test "moves a card from hand to discard pile and advances turn" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      card_to_discard = hd(current_player.hand)

      assert {:ok, game} = Game.draw_from_deck(game, current_player.id)
      assert {:ok, game} = Game.discard(game, current_player.id, card_to_discard.id)

      current_player = Enum.at(game.players, 0)
      refute card_to_discard.id in Enum.map(current_player.hand, & &1.id)
      assert hd(game.discard_pile).id == card_to_discard.id
      assert game.turn == 1
      refute game.drawn_this_turn
    end

    test "rejects discarding before drawing" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      card_to_discard = hd(current_player.hand)

      assert {:error, :must_draw_first} =
               Game.discard(game, current_player.id, card_to_discard.id)
    end

    test "rejects discarding a card not in hand" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      other_player = Enum.at(game.players, 1)
      card_from_other = hd(other_player.hand)

      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:error, :card_not_in_hand} =
               Game.discard(game, current_player.id, card_from_other.id)
    end

    test "rejects discarding out of turn" do
      game = started_game()
      other_player = Enum.at(game.players, 1)

      assert {:error, :not_your_turn} =
               Game.discard(game, other_player.id, "nonexistent")
    end

    test "picks up the morto when a player goes out with a canastra in 2p" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      [last_card] = [Card.new("last", :ace, :hearts, 20)]

      game = update_player_hand_cards(game, current_player.id, [last_card])
      game = %{game | drawn_this_turn: true}

      canastra =
        Meld.new(
          for {suit, i} <-
                Enum.with_index([
                  :hearts,
                  :diamonds,
                  :spades,
                  :clubs,
                  :hearts,
                  :diamonds,
                  :spades
                ]) do
            Card.new("canastra-#{i}", :four, suit, 5)
          end
        )

      game = put_in(game.teams.a.melds, [canastra])

      {:ok, game} = Game.discard(game, current_player.id, last_card.id)

      current_player = Enum.find(game.players, &(&1.id == current_player.id))
      assert game.morto == []
      assert game.morto_taken_by == :a
      assert length(current_player.hand) == 11
    end

    test "does not pick up the morto without a canastra" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      [last_card] = [Card.new("last", :ace, :hearts, 20)]

      game = update_player_hand_cards(game, current_player.id, [last_card])
      game = %{game | drawn_this_turn: true}
      {:ok, game} = Game.discard(game, current_player.id, last_card.id)

      assert length(game.morto) == 11
      assert game.morto_taken_by == nil
      current_player = Enum.find(game.players, &(&1.id == current_player.id))
      assert current_player.hand == []
    end

    test "picks up the morto for the teammate in 4p" do
      game =
        Game.new("game-1", 4)
        |> add_players([
          {"user-1", 0, :a},
          {"user-2", 1, :b},
          {"user-3", 2, :a},
          {"user-4", 3, :b}
        ])
        |> then(fn game ->
          {:ok, game} = Game.start(game, 42)
          game
        end)

      current_player = Enum.at(game.players, game.turn)

      teammate =
        Enum.find(game.players, &(&1.team == current_player.team and &1.id != current_player.id))

      [last_card] = [Card.new("last", :ace, :hearts, 20)]

      game = update_player_hand_cards(game, current_player.id, [last_card])
      game = %{game | drawn_this_turn: true}

      canastra =
        Meld.new(
          for {suit, i} <-
                Enum.with_index([
                  :hearts,
                  :diamonds,
                  :spades,
                  :clubs,
                  :hearts,
                  :diamonds,
                  :spades
                ]) do
            Card.new("canastra-#{i}", :four, suit, 5)
          end
        )

      game = put_in(game.teams.a.melds, [canastra])

      {:ok, game} = Game.discard(game, current_player.id, last_card.id)

      teammate = Enum.find(game.players, &(&1.id == teammate.id))
      assert game.morto == []
      assert game.morto_taken_by == :a
      assert length(teammate.hand) == 22
    end
  end

  describe "current_player/1" do
    test "returns the player whose turn it is" do
      game = started_game()
      assert %Game.Player{seat: 0} = Game.current_player(game)
    end

    test "returns nil for a game with no players" do
      game = Game.new("game-1", 2)
      assert Game.current_player(game) == nil
    end
  end

  describe "finish/2" do
    test "marks the game as finished with a winner" do
      game = started_game()
      game = Game.finish(game, :a)

      assert game.status == :finished
      assert game.winner == :a
    end

    test "rejects invalid winners" do
      game = started_game()

      # Built at runtime so the type checker doesn't reject the invalid value at compile time
      invalid_winner = Enum.random([:c])

      assert_raise FunctionClauseError, fn ->
        Game.finish(game, invalid_winner)
      end
    end
  end

  describe "turn rotation" do
    test "discard advances the turn to the next player" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      card_to_discard = hd(current_player.hand)

      {:ok, game} = Game.draw_from_deck(game, current_player.id)
      {:ok, game} = Game.discard(game, current_player.id, card_to_discard.id)

      assert game.turn == 1
      assert Game.current_player(game).seat == 1
    end

    test "turn wraps around after the last player" do
      game =
        Game.new("game-1", 2)
        |> add_players([{"user-1", 0, :a}, {"user-2", 1, :b}])
        |> then(fn game ->
          {:ok, game} = Game.start(game, 42)
          game
        end)

      first_player = Enum.at(game.players, 0)
      second_player = Enum.at(game.players, 1)

      # First player's turn
      first_card = hd(first_player.hand)
      {:ok, game} = Game.draw_from_deck(game, first_player.id)
      {:ok, game} = Game.discard(game, first_player.id, first_card.id)

      # Second player's turn
      second_card = hd(second_player.hand)
      {:ok, game} = Game.draw_from_deck(game, second_player.id)
      {:ok, game} = Game.discard(game, second_player.id, second_card.id)

      assert game.turn == 0
      assert Game.current_player(game).seat == 0
    end
  end

  describe "status transitions" do
    test "new game starts in waiting status" do
      game = Game.new("game-1", 2)
      assert game.status == :waiting
    end

    test "starting transitions from waiting to playing" do
      game =
        Game.new("game-1", 2)
        |> add_players([{"user-1", 0, :a}, {"user-2", 1, :b}])

      assert {:ok, game} = Game.start(game, 42)
      assert game.status == :playing
    end

    test "actions are blocked while waiting" do
      game = Game.new("game-1", 2)
      assert {:error, :game_not_playing} = Game.draw_from_deck(game, "player-0")
      assert {:error, :game_not_playing} = Game.discard(game, "player-0", "x")
      assert {:error, :game_not_playing} = Game.meld(game, "player-0", ["x"])
    end

    test "actions are blocked when finished" do
      game = started_game() |> Game.finish(:a)

      assert {:error, :game_not_playing} = Game.draw_from_deck(game, "player-0")
      assert {:error, :game_not_playing} = Game.discard(game, "player-0", "x")
      assert {:error, :game_not_playing} = Game.meld(game, "player-0", ["x"])
    end
  end

  describe "apply_black_three_penalties/1" do
    test "applies a -100 penalty per black three in a team's hands" do
      game = started_game()
      [player_0, player_1] = Enum.sort_by(game.players, & &1.seat)

      game =
        update_player_hand_cards(game, player_0.id, [
          Card.new("b3-1", :three, :spades, 5),
          Card.new("b3-2", :three, :clubs, 5)
        ])

      game =
        update_player_hand_cards(game, player_1.id, [
          Card.new("b3-3", :three, :spades, 5)
        ])

      game = Game.apply_black_three_penalties(game)

      assert game.teams.a.score == -200
      assert game.teams.b.score == -100
    end

    test "ignores red threes and other cards" do
      game = started_game()
      [player_0 | _] = Enum.sort_by(game.players, & &1.seat)

      game =
        update_player_hand_cards(game, player_0.id, [
          Card.new("r3", :three, :hearts, 5),
          Card.new("b3", :three, :spades, 5),
          Card.new("seven", :four, :hearts, 5)
        ])

      game = Game.apply_black_three_penalties(game)

      assert game.teams.a.score == -100
    end
  end

  describe "round_breakdown/1" do
    test "returns points, bonuses, and penalties per team" do
      game = started_game()
      [player_0, player_1] = Enum.sort_by(game.players, & &1.seat)

      limpa =
        Meld.new(
          for {suit, i} <-
                Enum.with_index([
                  :hearts,
                  :diamonds,
                  :spades,
                  :clubs,
                  :hearts,
                  :diamonds,
                  :spades
                ]) do
            Card.new("limpa-#{i}", :four, suit, 5)
          end
        )

      red_three_meld =
        Meld.new([
          Card.new("r3", :three, :hearts, 5),
          Card.new("four-1", :four, :hearts, 5),
          Card.new("four-2", :four, :diamonds, 5)
        ])

      game =
        game
        |> put_in([Access.key(:teams), :a, Access.key(:melds)], [limpa, red_three_meld])
        |> update_player_hand_cards(player_0.id, [Card.new("b3", :three, :spades, 5)])
        |> update_player_hand_cards(player_1.id, [Card.new("b3-2", :three, :clubs, 5)])

      breakdown = Game.round_breakdown(game)

      # Limpa: 7 * 5 = 35 meld points + 500 canastra
      # Red three meld: 3 * 5 = 15 meld points + 100 red three bonus
      # Black three penalty: -100
      assert breakdown.a.meld_points == 35 + 15
      assert breakdown.a.canastra_bonus == 500
      assert breakdown.a.red_three_bonus == 100
      assert breakdown.a.black_three_penalty == -100
      assert breakdown.a.round_total == 35 + 15 + 500 + 100 - 100

      assert breakdown.b.black_three_penalty == -100
      assert breakdown.b.round_total == -100
    end
  end

  describe "score_round/1" do
    test "scores meld points, canastra bonuses, red threes, and black threes" do
      game = started_game()
      [player_0, player_1] = Enum.sort_by(game.players, & &1.seat)

      limpa =
        Meld.new(
          for {suit, i} <-
                Enum.with_index([
                  :hearts,
                  :diamonds,
                  :spades,
                  :clubs,
                  :hearts,
                  :diamonds,
                  :spades
                ]) do
            Card.new("limpa-#{i}", :four, suit, 5)
          end
        )

      suja =
        Meld.new([
          Card.new("suja-wild", :two, :spades, 20)
          | for(
              {suit, i} <-
                Enum.with_index([:hearts, :diamonds, :spades, :clubs, :hearts, :diamonds]),
              do: Card.new("suja-#{i}", :ace, suit, 5)
            )
        ])

      red_three_meld =
        Meld.new([
          Card.new("r3", :three, :hearts, 5),
          Card.new("four-1", :four, :hearts, 5),
          Card.new("four-2", :four, :diamonds, 5)
        ])

      game =
        game
        |> put_in([Access.key(:teams), :a, Access.key(:melds)], [limpa, suja, red_three_meld])
        |> update_player_hand_cards(player_0.id, [Card.new("b3", :three, :spades, 5)])
        |> update_player_hand_cards(player_1.id, [Card.new("b3-2", :three, :clubs, 5)])

      game = Game.score_round(game)

      # Limpa: 7 * 5 + 500 = 535
      # Suja: 6 * 5 + 20 + 300 = 350
      # Red three meld: 3 * 5 + 100 = 115
      # Black three penalty: -100
      assert game.teams.a.score == 535 + 350 + 115 - 100
      assert game.teams.b.score == -100
    end

    test "finishes the game when a team reaches the target score" do
      game = started_game()

      game = %{game | target_score: 500}

      limpa =
        Meld.new(
          for {suit, i} <-
                Enum.with_index([
                  :hearts,
                  :diamonds,
                  :spades,
                  :clubs,
                  :hearts,
                  :diamonds,
                  :spades
                ]) do
            Card.new("limpa-#{i}", :four, suit, 5)
          end
        )

      game = put_in(game.teams.a.melds, [limpa])
      game = Game.score_round(game)

      assert game.status == :finished
      assert game.winner == :a
    end
  end

  describe "match_winner/1" do
    test "returns the winning team when target score is reached" do
      game = started_game()
      game = put_in(game.teams.a.score, 3000)

      assert Game.match_winner(game) == {:ok, :a}
    end

    test "returns :none when no team has reached the target" do
      game = started_game()
      assert Game.match_winner(game) == :none
    end
  end

  describe "place_red_three/3" do
    defp game_with_red_three do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      red_three = Card.new("r3", :three, :hearts, 5)
      game = update_player_hand_cards(game, current_player.id, [red_three | current_player.hand])
      {game, current_player, red_three}
    end

    test "places a red 3 in the team's meld area and draws a replacement" do
      {game, current_player, red_three} = game_with_red_three()
      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      hand_size = length(Enum.at(game.players, game.turn).hand)
      [replacement | rest_of_deck] = game.deck

      assert {:ok, game} = Game.place_red_three(game, current_player.id, red_three.id)

      assert game.teams.a.red_threes == [red_three]
      assert game.teams.a.melds == []
      refute game.teams.a.first_meld_done
      assert game.deck == rest_of_deck

      player = Enum.at(game.players, game.turn)
      assert length(player.hand) == hand_size
      refute red_three in player.hand
      assert List.last(player.hand) == replacement
    end

    test "places without a replacement when the deck is empty" do
      {game, current_player, red_three} = game_with_red_three()
      {:ok, game} = Game.draw_from_deck(game, current_player.id)
      game = %{game | deck: []}
      hand_size = length(Enum.at(game.players, game.turn).hand)

      assert {:ok, game} = Game.place_red_three(game, current_player.id, red_three.id)
      assert game.teams.a.red_threes == [red_three]
      assert length(Enum.at(game.players, game.turn).hand) == hand_size - 1
    end

    test "requires drawing first" do
      {game, current_player, red_three} = game_with_red_three()

      assert {:error, :must_draw_first} =
               Game.place_red_three(game, current_player.id, red_three.id)
    end

    test "rejects a black 3 and any other card, leaving it in hand" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      black_three = Card.new("b3", :three, :spades, 5)
      ace = Card.new("ace", :ace, :hearts, 15)

      game =
        update_player_hand_cards(game, current_player.id, [black_three, ace | current_player.hand])

      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      for card <- [black_three, ace] do
        assert {:error, :not_a_red_three} =
                 Game.place_red_three(game, current_player.id, card.id)
      end

      assert game.teams.a.red_threes == []
    end

    test "rejects placing out of turn" do
      {game, current_player, red_three} = game_with_red_three()
      {:ok, game} = Game.draw_from_deck(game, current_player.id)
      other_player = Enum.find(game.players, &(&1.id != current_player.id))

      assert {:error, :not_your_turn} =
               Game.place_red_three(game, other_player.id, red_three.id)
    end

    test "rejects placing when the game is not playing" do
      game = Game.new("game-1", 2)

      assert {:error, :game_not_playing} = Game.place_red_three(game, "player-0", "r3")
    end

    test "placed red 3s earn the +100 bonus in scoring" do
      {game, current_player, red_three} = game_with_red_three()
      {:ok, game} = Game.draw_from_deck(game, current_player.id)
      {:ok, game} = Game.place_red_three(game, current_player.id, red_three.id)

      assert Game.round_breakdown(game).a.red_three_bonus == 100
      assert Game.round_breakdown(game).b.red_three_bonus == 0
      assert Game.apply_red_three_bonus(game).teams.a.score == 100
    end
  end

  describe "apply_red_three_bonus/1" do
    test "awards +100 for each red three in a team's melds" do
      game = started_game()

      red_three_meld =
        Meld.new([
          Card.new("r3-1", :three, :hearts, 5),
          Card.new("r3-2", :three, :diamonds, 5),
          Card.new("b3", :three, :spades, 5)
        ])

      game = put_in(game.teams.a.melds, [red_three_meld])
      game = Game.apply_red_three_bonus(game)

      assert game.teams.a.score == 200
      assert game.teams.b.score == 0
    end

    test "ignores black threes and other cards in melds" do
      game = started_game()

      meld =
        Meld.new([
          Card.new("b3", :three, :spades, 5),
          Card.new("seven", :four, :hearts, 5),
          Card.new("seven2", :four, :diamonds, 5)
        ])

      game = put_in(game.teams.a.melds, [meld])
      game = Game.apply_red_three_bonus(game)

      assert game.teams.a.score == 0
    end
  end

  describe "meld/3" do
    test "lays down a valid first meld meeting the minimum points" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      [_card_1, _card_2, _card_3, card_4 | rest] = current_player.hand

      # Replace four cards with aces to form a valid meld.
      matching_cards = [
        Card.new("meld-1", :ace, :hearts, 20),
        Card.new("meld-2", :ace, :diamonds, 20),
        Card.new("meld-3", :ace, :spades, 20),
        Card.new("meld-4", :ace, :clubs, 20)
      ]

      game = update_player_hand_cards(game, current_player.id, matching_cards ++ [card_4 | rest])

      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      meld_ids = Enum.map(matching_cards, & &1.id)
      assert {:ok, game} = Game.meld(game, current_player.id, meld_ids)

      current_player = Enum.at(game.players, game.turn)
      refute Enum.any?(current_player.hand, &(&1.id in meld_ids))
      assert length(game.teams.a.melds) == 1
      assert game.teams.a.first_meld_done
    end

    test "accepts a low-value first meld (no first-meld minimum)" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      [_card_1, _card_2, card_3 | rest] = current_player.hand

      # Three sevens are worth only 15 points.
      matching_cards = [
        Card.new("meld-1", :four, :hearts, 5),
        Card.new("meld-2", :four, :diamonds, 5),
        Card.new("meld-3", :four, :spades, 5)
      ]

      game = update_player_hand_cards(game, current_player.id, matching_cards ++ [card_3 | rest])

      {:ok, game} = Game.draw_from_deck(game, current_player.id)
      refute game.teams.a.first_meld_done

      meld_ids = Enum.map(matching_cards, & &1.id)
      assert {:ok, game} = Game.meld(game, current_player.id, meld_ids)
      assert length(game.teams.a.melds) == 1
      assert game.teams.a.first_meld_done
    end

    test "rejects an invalid meld" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      [card_1, card_2, card_3 | _rest] = current_player.hand

      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:error, :invalid_meld} =
               Game.meld(game, current_player.id, [card_1.id, card_2.id, card_3.id])
    end

    test "rejects a same-rank meld of a rank other than aces or 4s" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      kings = [
        Card.new("king-1", :king, :hearts, 10),
        Card.new("king-2", :king, :diamonds, 10),
        Card.new("king-3", :king, :spades, 10)
      ]

      game = update_player_hand_cards(game, current_player.id, kings ++ current_player.hand)
      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:error, :same_rank_meld_not_allowed} =
               Game.meld(game, current_player.id, Enum.map(kings, & &1.id))

      assert game.teams.a.melds == []
    end

    test "lays down a set of aces with a 2 as a wildcard" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      cards = [
        Card.new("ace-1", :ace, :hearts, 15),
        Card.new("ace-2", :ace, :diamonds, 15),
        Card.new("two-1", :two, :clubs, 20)
      ]

      game = update_player_hand_cards(game, current_player.id, cards ++ current_player.hand)
      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:ok, game} = Game.meld(game, current_player.id, Enum.map(cards, & &1.id))
      assert [_meld] = game.teams.a.melds
    end

    test "rejects melding before drawing" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      [card_1, card_2, card_3 | _rest] = current_player.hand

      assert {:error, :must_draw_first} =
               Game.meld(game, current_player.id, [card_1.id, card_2.id, card_3.id])
    end

    test "rejects melding out of turn" do
      game = started_game()
      other_player = Enum.at(game.players, 1)

      assert {:error, :not_your_turn} = Game.meld(game, other_player.id, ["x", "y", "z"])
    end

    test "lays down a sequence using a 2 as a wildcard" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      # 4♥ 6♥ with a 2♣ standing in for the 5♥.
      meld_cards = [
        Card.new("seq-4", :four, :hearts, 5),
        Card.new("seq-6", :six, :hearts, 5),
        Card.new("seq-2", :two, :clubs, 20)
      ]

      game = update_player_hand_cards(game, current_player.id, meld_cards ++ current_player.hand)
      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:ok, game} = Game.meld(game, current_player.id, Enum.map(meld_cards, & &1.id))

      assert [meld] = game.teams.a.melds
      assert Enum.map(meld.cards, & &1.id) == ["seq-4", "seq-2", "seq-6"]
    end
  end

  describe "add_to_meld/4" do
    test "adds a card to the end of a sequence" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      meld =
        Meld.new([
          Card.new("seq-4", :four, :hearts, 5),
          Card.new("seq-5", :five, :hearts, 5),
          Card.new("seq-6", :six, :hearts, 5)
        ])

      extra = Card.new("seq-7", :seven, :hearts, 5)

      game =
        game
        |> put_in([Access.key(:teams), :a, Access.key(:melds)], [meld])
        |> put_in([Access.key(:teams), :a, Access.key(:first_meld_done)], true)
        |> update_player_hand_cards(current_player.id, [extra | current_player.hand])

      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:ok, game} = Game.add_to_meld(game, current_player.id, 0, extra.id)
      assert [%Meld{cards: [_, _, _, %Card{id: "seq-7"}]}] = game.teams.a.melds
    end

    test "adds a matching card to an existing meld" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      meld =
        Meld.new([
          Card.new("four-1", :four, :hearts, 5),
          Card.new("four-2", :four, :diamonds, 5),
          Card.new("four-3", :four, :spades, 5)
        ])

      extra = Card.new("four-4", :four, :clubs, 5)

      game =
        game
        |> put_in([Access.key(:teams), :a, Access.key(:melds)], [meld])
        |> put_in([Access.key(:teams), :a, Access.key(:first_meld_done)], true)
        |> update_player_hand_cards(current_player.id, [extra | current_player.hand])

      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:ok, game} = Game.add_to_meld(game, current_player.id, 0, extra.id)

      [updated_meld] = game.teams.a.melds
      assert length(updated_meld.cards) == 4
      refute Enum.any?(current_player.hand, &(&1.id == extra.id))
    end

    test "rejects growing a same-rank meld of a rank other than aces or 4s" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      # A king set laid down before the aces-and-4s rule existed.
      meld =
        Meld.new([
          Card.new("king-1", :king, :hearts, 10),
          Card.new("king-2", :king, :diamonds, 10),
          Card.new("king-3", :king, :spades, 10)
        ])

      extra = Card.new("king-4", :king, :clubs, 10)

      game =
        game
        |> put_in([Access.key(:teams), :a, Access.key(:melds)], [meld])
        |> put_in([Access.key(:teams), :a, Access.key(:first_meld_done)], true)
        |> update_player_hand_cards(current_player.id, [extra | current_player.hand])

      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:error, :same_rank_meld_not_allowed} =
               Game.add_to_meld(game, current_player.id, 0, extra.id)
    end

    test "rejects adding a card of a different rank" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      meld =
        Meld.new([
          Card.new("four-1", :four, :hearts, 5),
          Card.new("four-2", :four, :diamonds, 5),
          Card.new("four-3", :four, :spades, 5)
        ])

      wrong = Card.new("eight", :eight, :clubs, 5)

      game =
        game
        |> put_in([Access.key(:teams), :a, Access.key(:melds)], [meld])
        |> put_in([Access.key(:teams), :a, Access.key(:first_meld_done)], true)
        |> update_player_hand_cards(current_player.id, [wrong | current_player.hand])

      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:error, :invalid_meld} = Game.add_to_meld(game, current_player.id, 0, wrong.id)
    end

    test "rejects adding to a meld before the first meld is done" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      meld =
        Meld.new([
          Card.new("four-1", :four, :hearts, 5),
          Card.new("four-2", :four, :diamonds, 5),
          Card.new("four-3", :four, :spades, 5)
        ])

      extra = Card.new("four-4", :four, :clubs, 5)

      game =
        game
        |> put_in([Access.key(:teams), :a, Access.key(:melds)], [meld])
        |> update_player_hand_cards(current_player.id, [extra | current_player.hand])

      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:error, :invalid_meld} = Game.add_to_meld(game, current_player.id, 0, extra.id)
    end

    test "rejects adding to a meld out of turn" do
      game = started_game()
      other_player = Enum.at(game.players, 1)

      assert {:error, :not_your_turn} =
               Game.add_to_meld(game, other_player.id, 0, "any-card")
    end
  end

  describe "rejoin_player/4" do
    test "re-adds a player to a playing game" do
      game = started_game()
      [player_0, player_1] = Enum.sort_by(game.players, & &1.seat)

      game =
        game
        |> Map.put(:players, [player_0])
        |> put_in([Access.key(:teams), :b, Access.key(:player_ids)], [])

      assert {:ok, game} =
               Game.rejoin_player(game, player_1.user_id, player_1.seat, player_1.team)

      assert length(game.players) == 2
      assert Enum.any?(game.players, &(&1.user_id == player_1.user_id))
      assert game.teams.b.player_ids == ["player-1"]
    end

    test "rejects rejoining when the seat is taken" do
      game = started_game()
      [player_0 | _] = Enum.sort_by(game.players, & &1.seat)

      assert {:error, :seat_taken} =
               Game.rejoin_player(game, "new-user", player_0.seat, player_0.team)
    end

    test "rejects rejoining a waiting game" do
      game = Game.new("game-1", 2) |> add_players([{"user-1", 0, :a}])

      assert {:error, :game_not_playing} =
               Game.rejoin_player(game, "user-2", 1, :b)
    end
  end

  describe "replace_joker/4" do
    test "replaces a joker with a matching natural card" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      joker = Card.new("joker", :joker, nil, 50)
      natural = Card.new("natural", :four, :hearts, 5)

      meld =
        Meld.new([
          Card.new("four-1", :four, :diamonds, 5),
          Card.new("four-2", :four, :spades, 5),
          joker
        ])

      game = put_in(game.teams.a.melds, [meld])
      game = update_player_hand_cards(game, current_player.id, [natural | current_player.hand])
      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:ok, game} = Game.replace_joker(game, current_player.id, 0, natural.id)

      [updated_meld] = game.teams.a.melds
      refute Enum.any?(updated_meld.cards, &(&1.id == "joker"))
      assert Enum.any?(updated_meld.cards, &(&1.id == natural.id))

      current_player = Enum.find(game.players, &(&1.id == current_player.id))
      assert Enum.any?(current_player.hand, &(&1.id == "joker"))
    end

    test "replaces a 2 filling a gap in a sequence with the missing card" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      wildcard = Card.new("seq-2", :two, :clubs, 20)
      natural = Card.new("seq-5", :five, :hearts, 5)

      meld =
        Meld.new([
          Card.new("seq-4", :four, :hearts, 5),
          Card.new("seq-6", :six, :hearts, 5),
          wildcard
        ])

      game = put_in(game.teams.a.melds, [meld])
      game = update_player_hand_cards(game, current_player.id, [natural | current_player.hand])
      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:ok, game} = Game.replace_joker(game, current_player.id, 0, natural.id)
      assert [%Meld{cards: cards}] = game.teams.a.melds
      assert Enum.map(cards, & &1.id) == ["seq-4", "seq-5", "seq-6"]

      current_player = Enum.find(game.players, &(&1.id == current_player.id))
      assert Enum.any?(current_player.hand, &(&1.id == wildcard.id))
    end

    test "rejects replacing when the meld has no joker" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      natural = Card.new("natural", :four, :hearts, 5)

      meld =
        Meld.new([
          Card.new("four-1", :four, :diamonds, 5),
          Card.new("four-2", :four, :spades, 5),
          Card.new("four-3", :four, :clubs, 5)
        ])

      game = put_in(game.teams.a.melds, [meld])
      game = update_player_hand_cards(game, current_player.id, [natural | current_player.hand])
      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:error, :no_joker_in_meld} =
               Game.replace_joker(game, current_player.id, 0, natural.id)
    end

    test "rejects replacing with a card of a different rank" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      joker = Card.new("joker", :joker, nil, 50)
      wrong_card = Card.new("wrong", :eight, :hearts, 5)

      meld =
        Meld.new([
          Card.new("four-1", :four, :diamonds, 5),
          Card.new("four-2", :four, :spades, 5),
          joker
        ])

      game = put_in(game.teams.a.melds, [meld])
      game = update_player_hand_cards(game, current_player.id, [wrong_card | current_player.hand])
      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:error, :invalid_replacement_card} =
               Game.replace_joker(game, current_player.id, 0, wrong_card.id)
    end

    test "rejects replacing with an invalid meld index" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      natural = Card.new("natural", :four, :hearts, 5)

      game = update_player_hand_cards(game, current_player.id, [natural | current_player.hand])
      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:error, :invalid_meld_index} =
               Game.replace_joker(game, current_player.id, 99, natural.id)
    end

    test "rejects replacing when the game is not playing" do
      game = Game.new("game-1", 2)

      assert {:error, :game_not_playing} =
               Game.replace_joker(game, "player-0", 0, "x")
    end

    test "rejects replacement that leaves an invalid meld" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)

      joker = Card.new("joker", :joker, nil, 50)
      natural = Card.new("natural", :four, :hearts, 5)

      meld =
        Meld.new([
          Card.new("four-1", :four, :diamonds, 5),
          joker
        ])

      game = put_in(game.teams.a.melds, [meld])
      game = update_player_hand_cards(game, current_player.id, [natural | current_player.hand])
      {:ok, game} = Game.draw_from_deck(game, current_player.id)

      assert {:error, :invalid_meld} =
               Game.replace_joker(game, current_player.id, 0, natural.id)
    end
  end

  describe "pickup_morto/2" do
    test "returns an error when the morto is empty" do
      game = started_game()
      game = %{game | morto: []}

      assert {:error, :empty_morto} = Game.pickup_morto(game, "player-0")
    end

    test "continues discard normally when morto pickup fails" do
      game = started_game()
      current_player = Enum.at(game.players, game.turn)
      [last_card] = [Card.new("last", :ace, :hearts, 20)]

      game = update_player_hand_cards(game, current_player.id, [last_card])
      game = %{game | drawn_this_turn: true, morto: []}

      canastra =
        Meld.new(
          for {suit, i} <-
                Enum.with_index([
                  :hearts,
                  :diamonds,
                  :spades,
                  :clubs,
                  :hearts,
                  :diamonds,
                  :spades
                ]) do
            Card.new("canastra-#{i}", :four, suit, 5)
          end
        )

      game = put_in(game.teams.a.melds, [canastra])

      assert {:ok, game} = Game.discard(game, current_player.id, last_card.id)
      assert game.turn == 1
    end
  end

  defp add_players(game, players) do
    Enum.reduce(players, game, fn {user_id, seat, team}, acc ->
      {:ok, updated} = Game.add_player(acc, user_id, seat, team)
      updated
    end)
  end

  defp started_game do
    Game.new("game-1", 2)
    |> add_players([{"user-1", 0, :a}, {"user-2", 1, :b}])
    |> then(fn game ->
      {:ok, game} = Game.start(game, 42)
      game
    end)
  end

  # Player 0's turn with a known hand and a discard pile of
  # [top | rest] (top first).
  defp discard_game(hand, pile, melds \\ []) do
    game = started_game()
    player = Enum.at(game.players, game.turn)

    game =
      game
      |> update_player_hand_cards(player.id, hand)
      |> Map.put(:discard_pile, pile)
      |> put_in([Access.key(:teams), :a, Access.key(:melds)], melds)
      |> put_in([Access.key(:teams), :a, Access.key(:first_meld_done)], melds != [])

    {game, player}
  end

  defp hand_of(game, player_id), do: Enum.find(game.players, &(&1.id == player_id)).hand

  defp update_player_hand_cards(game, player_id, new_hand) do
    players =
      Enum.map(game.players, fn player ->
        if player.id == player_id do
          %{player | hand: new_hand}
        else
          player
        end
      end)

    %{game | players: players}
  end
end
