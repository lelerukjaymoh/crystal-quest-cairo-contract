use starknet::{ContractAddress, get_caller_address, get_block_timestamp};

// Player profile structure
#[derive(Drop, Serde, starknet::Store)]
pub struct Player {
    pub username: ByteArray,
    pub coins: u256,
    pub total_score: u256,
    pub games_played: u32,
    pub is_registered: bool,
    pub registration_time: u64,
}

// Game session structure
#[derive(Drop, Serde, starknet::Store)]
pub struct GameSession {
    pub player: ContractAddress,
    pub level: u32,
    pub score: u256,
    pub moves_left: u32,
    pub start_time: u64,
    pub commit_hash: felt252,
    pub is_active: bool,
}

// Level progress structure
#[derive(Drop, Serde, starknet::Store)]
pub struct LevelProgress {
    pub level: u32,
    pub best_score: u256,
    pub best_moves: u32,
    pub stars_earned: u8, // 0-3 stars
    pub completed: bool,
    pub completion_time: u64,
}

// Tournament structure
#[derive(Drop, Serde, starknet::Store)]
pub struct Tournament {
    pub id: u256,
    pub creator: ContractAddress,
    pub entry_fee: u256,
    pub prize_pool: u256,
    pub start_time: u64,
    pub duration: u64,
    pub max_participants: u32,
    pub current_participants: u32,
    pub is_active: bool,
    pub winner: ContractAddress,
}

// Leaderboard entry
#[derive(Drop, Serde, starknet::Store)]
pub struct LeaderboardEntry {
    pub player: ContractAddress,
    pub score: u256,
    pub rank: u32,
}

// Interface definition
#[starknet::interface]
pub trait ICandyCrushGame<TContractState> {
    // Player management
    fn register_player(ref self: TContractState, username: ByteArray);
    fn get_player_info(self: @TContractState, player: ContractAddress) -> Player;
    fn get_player_level_progress(
        self: @TContractState, 
        player: ContractAddress, 
        level: u32
    ) -> LevelProgress;
    
    // Game sessions
    fn start_game(ref self: TContractState, level: u32, commit_hash: felt252);
    fn end_game(ref self: TContractState, score: u256, moves_used: u32, proof: Array<felt252>);
    fn get_active_session(self: @TContractState, player: ContractAddress) -> GameSession;
    
    // Economy
    fn claim_daily_reward(ref self: TContractState);
    
    // Tournaments
    fn create_tournament(
        ref self: TContractState, 
        entry_fee: u256, 
        duration: u64, 
        max_participants: u32
    ) -> u256;
    fn join_tournament(ref self: TContractState, tournament_id: u256);
    fn end_tournament(ref self: TContractState, tournament_id: u256);
    fn get_tournament_info(self: @TContractState, tournament_id: u256) -> Tournament;
    
    // Leaderboard
    fn get_leaderboard(
        self: @TContractState, 
        start: u32, 
        count: u32
    ) -> Array<LeaderboardEntry>;
    
    // Admin functions
    fn set_coin_price(ref self: TContractState, price: u256);
    fn set_base_reward(ref self: TContractState, reward: u256);
    fn withdraw_funds(ref self: TContractState, amount: u256);
}

#[starknet::contract]
mod CandyCrushGame {
    use starknet::contract_address_const;
use starknet::storage::StorageMapWriteAccess;
use starknet::storage::StorageMapReadAccess;
use starknet::storage::StoragePointerWriteAccess;
use starknet::storage::StoragePointerReadAccess;
use super::{Player, GameSession, LevelProgress, Tournament, LeaderboardEntry};
    use starknet::{ContractAddress, get_caller_address, get_block_timestamp};

    #[storage]
    struct Storage {
        // Contract owner
        owner: ContractAddress,
        
        // Player data
        players: LegacyMap<ContractAddress, Player>,
        username_taken: LegacyMap<felt252, bool>,
        
        // Game sessions
        active_sessions: LegacyMap<ContractAddress, GameSession>,
        
        // Level progress per player
        player_progress: LegacyMap<(ContractAddress, u32), LevelProgress>,
        
        // Global leaderboard (top 100)
        leaderboard: LegacyMap<u32, LeaderboardEntry>,
        leaderboard_size: u32,
        
        // Tournaments
        tournaments: LegacyMap<u256, Tournament>,
        tournament_participants: LegacyMap<(u256, ContractAddress), bool>,
        tournament_scores: LegacyMap<(u256, ContractAddress), u256>,
        tournament_counter: u256,
        
        // Rewards and economics
        coin_price: u256, // Price per coin in wei
        reward_pool: u256,
        daily_reward_claimed: LegacyMap<(ContractAddress, u64), bool>,
        
        // Game configuration
        max_level: u32,
        base_coin_reward: u256,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    enum Event {
        PlayerRegistered: PlayerRegistered,
        GameStarted: GameStarted,
        GameEnded: GameEnded,
        LevelCompleted: LevelCompleted,
        RewardClaimed: RewardClaimed,
        TournamentCreated: TournamentCreated,
        TournamentJoined: TournamentJoined,
        TournamentEnded: TournamentEnded,
        LeaderboardUpdated: LeaderboardUpdated,
    }

    #[derive(Drop, starknet::Event)]
    struct PlayerRegistered {
        #[key]
        player: ContractAddress,
        username: ByteArray,
    }

    #[derive(Drop, starknet::Event)]
    struct GameStarted {
        #[key]
        player: ContractAddress,
        level: u32,
        commit_hash: felt252,
    }

    #[derive(Drop, starknet::Event)]
    struct GameEnded {
        #[key]
        player: ContractAddress,
        level: u32,
        score: u256,
        moves_used: u32,
    }

    #[derive(Drop, starknet::Event)]
    struct LevelCompleted {
        #[key]
        player: ContractAddress,
        level: u32,
        score: u256,
        stars: u8,
    }

    #[derive(Drop, starknet::Event)]
    struct RewardClaimed {
        #[key]
        player: ContractAddress,
        amount: u256,
        reward_type: ByteArray,
    }

    #[derive(Drop, starknet::Event)]
    struct TournamentCreated {
        #[key]
        tournament_id: u256,
        creator: ContractAddress,
        entry_fee: u256,
    }

    #[derive(Drop, starknet::Event)]
    struct TournamentJoined {
        #[key]
        tournament_id: u256,
        #[key]
        player: ContractAddress,
    }

    #[derive(Drop, starknet::Event)]
    struct TournamentEnded {
        #[key]
        tournament_id: u256,
        winner: ContractAddress,
        prize: u256,
    }

    #[derive(Drop, starknet::Event)]
    struct LeaderboardUpdated {
        #[key]
        player: ContractAddress,
        new_rank: u32,
        score: u256,
    }

    #[constructor]
    fn constructor(ref self: ContractState, owner: ContractAddress) {
        self.owner.write(owner);
        self.coin_price.write(1000000000000000); // 0.001 ETH per coin
        self.base_coin_reward.write(10);
        self.max_level.write(1000);
        self.tournament_counter.write(0);
        self.leaderboard_size.write(0);
    }

    // Modifiers
    fn only_owner(self: @ContractState) {
        let caller = get_caller_address();
        assert(caller == self.owner.read(), 'Only owner can call');
    }

    fn only_registered(self: @ContractState) {
        let caller = get_caller_address();
        assert(self.players.read(caller).is_registered, 'Player not registered');
    }

    #[abi(embed_v0)]
    impl CandyCrushGameImpl of super::ICandyCrushGame<ContractState> {
        // Player registration and management
        fn register_player(ref self: ContractState, username: ByteArray) {
            let caller = get_caller_address();
            assert(!self.players.read(caller).is_registered, 'Already registered');
            
            // Username check
            let username_hash = core::poseidon::poseidon_hash_span(array![selector!("username")].span());
            assert(!self.username_taken.read(username_hash), 'Username taken');
            
            let player = Player {
                username: username.clone(),
                coins: 100, // Starting coins
                total_score: 0,
                games_played: 0,
                is_registered: true,
                registration_time: get_block_timestamp(),
            };
            
            self.players.write(caller, player);
            self.username_taken.write(username_hash, true);
            
            self.emit(PlayerRegistered { player: caller, username });
        }

        fn get_player_info(self: @ContractState, player: ContractAddress) -> Player {
            self.players.read(player)
        }

        fn get_player_level_progress(
            self: @ContractState, 
            player: ContractAddress, 
            level: u32
        ) -> LevelProgress {
            self.player_progress.read((player, level))
        }

        // Game session management
        fn start_game(ref self: ContractState, level: u32, commit_hash: felt252) {
            only_registered(@self);
            let caller = get_caller_address();
            
            // Ensure no active session
            let current_session = self.active_sessions.read(caller);
            assert(!current_session.is_active, 'Game already active');
            
            // Validate level
            assert(level > 0 && level <= self.max_level.read(), 'Invalid level');
            
            let session = GameSession {
                player: caller,
                level,
                score: 0,
                moves_left: get_level_moves(@self, level),
                start_time: get_block_timestamp(),
                commit_hash,
                is_active: true,
            };
            
            self.active_sessions.write(caller, session);
            
            self.emit(GameStarted { player: caller, level, commit_hash });
        }

        fn end_game(ref self: ContractState, score: u256, moves_used: u32, proof: Array<felt252>) {
            only_registered(@self);
            let caller = get_caller_address();
            
            let session = self.active_sessions.read(caller);
            assert(session.is_active, 'No active game');
            
            // Verify game proof
            verify_game_proof(@self, session.commit_hash, score, moves_used, proof);
            
            // Update session in storage
            let updated_session = GameSession {
                player: session.player,
                level: session.level,
                score: score,
                moves_left: session.moves_left,
                start_time: session.start_time,
                commit_hash: session.commit_hash,
                is_active: false,
            };
            self.active_sessions.write(caller, updated_session);
            
            // Update player stats
            let mut player = self.players.read(caller);
            let player_total_score_before = player.total_score;
            player.total_score += score;
            player.games_played += 1;

            // Calculate and distribute rewards
            let reward = calculate_reward(@self, score, moves_used, session.level);
            if reward > 0 {
                player.coins += reward;
                self.emit(RewardClaimed { 
                    player: caller, 
                    amount: reward, 
                    reward_type: "game_completion" 
                });
            }

            self.players.write(caller, player);

            // Update level progress
            update_level_progress(ref self, caller, session.level, score, moves_used);

            // Update leaderboard 
            update_leaderboard(ref self, caller, player_total_score_before);

            self.emit(GameEnded { 
                player: caller, 
                level: session.level, 
                score, 
                moves_used 
            });
        }

        fn get_active_session(self: @ContractState, player: ContractAddress) -> GameSession {
            self.active_sessions.read(player)
        }

        fn claim_daily_reward(ref self: ContractState) {
            only_registered(@self);
            let caller = get_caller_address();
            let current_day = get_block_timestamp() / 86400; // Seconds in a day
            
            assert(
                !self.daily_reward_claimed.read((caller, current_day)), 
                'Daily reward already claimed'
            );
            
            let mut player = self.players.read(caller);
            let reward = self.base_coin_reward.read();
            player.coins += reward;
            
            self.players.write(caller, player);
            self.daily_reward_claimed.write((caller, current_day), true);
            
            self.emit(RewardClaimed { 
                player: caller, 
                amount: reward, 
                reward_type: "daily_reward" 
            });
        }

        // Tournament system
        fn create_tournament(
            ref self: ContractState, 
            entry_fee: u256, 
            duration: u64, 
            max_participants: u32
        ) -> u256 {
            only_registered(@self);
            let caller = get_caller_address();
            
            let tournament_id = self.tournament_counter.read() + 1;
            self.tournament_counter.write(tournament_id);
            
            let tournament = Tournament {
                id: tournament_id,
                creator: caller,
                entry_fee,
                prize_pool: 0,
                start_time: get_block_timestamp(),
                duration,
                max_participants,
                current_participants: 0,
                is_active: true,
                winner: contract_address_const::<0>(),
            };
            
            self.tournaments.write(tournament_id, tournament);
            
            self.emit(TournamentCreated { tournament_id, creator: caller, entry_fee });
            
            tournament_id
        }

        fn join_tournament(ref self: ContractState, tournament_id: u256) {
            only_registered(@self);
            let caller = get_caller_address();
            
            let mut tournament = self.tournaments.read(tournament_id);
            assert(tournament.is_active, 'Tournament not active');
            assert(
                tournament.current_participants < tournament.max_participants, 
                'Tournament full'
            );
            assert(
                !self.tournament_participants.read((tournament_id, caller)), 
                'Already joined'
            );
            
            // Deduct entry fee from player's coins
            let mut player = self.players.read(caller);
            assert(player.coins >= tournament.entry_fee, 'Insufficient coins');
            player.coins -= tournament.entry_fee;
            self.players.write(caller, player);
            
            // Update tournament
            tournament.current_participants += 1;
            tournament.prize_pool += tournament.entry_fee;
            self.tournaments.write(tournament_id, tournament);
            
            self.tournament_participants.write((tournament_id, caller), true);
            self.tournament_scores.write((tournament_id, caller), 0);
            
            self.emit(TournamentJoined { tournament_id, player: caller });
        }

        fn end_tournament(ref self: ContractState, tournament_id: u256) {
            let mut tournament = self.tournaments.read(tournament_id);
            assert(tournament.is_active, 'Tournament not active');
            
            let current_time = get_block_timestamp();
            assert(
                current_time >= tournament.start_time + tournament.duration, 
                'Tournament still ongoing'
            );
            
            // Find winner 
            let winner = contract_address_const::<0>();
            
            if winner != contract_address_const::<0>() {
                // Distribute prize to winner
                let mut winner_player = self.players.read(winner);
                winner_player.coins += tournament.prize_pool;
                self.players.write(winner, winner_player);
                
                tournament.winner = winner;
                
                self.emit(RewardClaimed { 
                    player: winner, 
                    amount: tournament.prize_pool, 
                    reward_type: "tournament_prize" 
                });
            }
            
            let prize_pool = tournament.prize_pool;
            tournament.is_active = false;
            self.tournaments.write(tournament_id, tournament);

            self.emit(TournamentEnded { 
                tournament_id, 
                winner, 
                prize: prize_pool
            });
        }

        fn get_tournament_info(self: @ContractState, tournament_id: u256) -> Tournament {
            self.tournaments.read(tournament_id)
        }

        // Leaderboard
        fn get_leaderboard(self: @ContractState, start: u32, count: u32) -> Array<LeaderboardEntry> {
            let mut result = array![];
            let board_size = self.leaderboard_size.read();
            
            let end = if start + count > board_size { board_size } else { start + count };
            
            let mut i = start;
            while i < end {
                result.append(self.leaderboard.read(i));
                i += 1;
            };
            
            result
        }

        // Admin functions
        fn set_coin_price(ref self: ContractState, price: u256) {
            only_owner(@self);
            self.coin_price.write(price);
        }

        fn set_base_reward(ref self: ContractState, reward: u256) {
            only_owner(@self);
            self.base_coin_reward.write(reward);
        }

        fn withdraw_funds(ref self: ContractState, amount: u256) {
            only_owner(@self);
            // Implementation for withdrawing contract funds
        }
    }

    // Internal helper functions
    fn get_level_moves(self: @ContractState, level: u32) -> u32 {
        // Base moves calculation - can be customized per level
        if level <= 10 { 30 }
        else if level <= 50 { 25 }
        else if level <= 100 { 20 }
        else { 15 }
    }

    fn verify_game_proof(
        self: @ContractState, 
        commit_hash: felt252, 
        score: u256, 
        moves_used: u32, 
        proof: Array<felt252>
    ) {
        // TODO: implement proof verification logic
        assert(proof.len() > 0, 'Invalid proof');
    }

    fn update_level_progress(
        ref self: ContractState, 
        player: ContractAddress, 
        level: u32, 
        score: u256, 
        moves_used: u32
    ) {
        let progress_storage = self.player_progress.read((player, level));
        let max_moves = get_level_moves(@self, level);

        if score > progress_storage.best_score || !progress_storage.completed {
            // Calculate stars based on moves efficiency
            let stars = if moves_used <= max_moves / 3 { 3 }
            else if moves_used <= max_moves / 2 { 2 }
            else { 1 };

            let new_stars = if stars > progress_storage.stars_earned { stars } else { progress_storage.stars_earned };

            let updated_progress = LevelProgress {
                level: progress_storage.level,
                best_score: score,
                best_moves: moves_used,
                stars_earned: new_stars,
                completed: true,
                completion_time: get_block_timestamp(),
            };

            self.player_progress.write((player, level), updated_progress);

            self.emit(LevelCompleted { player, level, score, stars });
        }
    }

    fn calculate_reward(
        self: @ContractState, 
        score: u256, 
        moves_used: u32, 
        level: u32
    ) -> u256 {
        let base_reward = self.base_coin_reward.read();
        let level_multiplier = (level / 10) + 1;
        let max_moves = get_level_moves(self, level);
        
        // Efficiency bonus
        let efficiency_bonus = if moves_used <= max_moves / 3 { 3 }
        else if moves_used <= max_moves / 2 { 2 }
        else { 1 };
        
        base_reward * level_multiplier.into() * efficiency_bonus.into()
    }

    fn update_leaderboard(ref self: ContractState, player: ContractAddress, total_score: u256) {
        let board_size = self.leaderboard_size.read();
        
        // Simple insertion for leaderboard update
        let mut insert_position = board_size;
        
        // Find insertion position
        let mut i = 0;
        while i < board_size {
            let entry = self.leaderboard.read(i);
            if entry.player == player {
                // Player already on leaderboard, update score
                let updated_entry = LeaderboardEntry {
                    player,
                    score: total_score,
                    rank: i + 1,
                };
                self.leaderboard.write(i, updated_entry);
                return;
            } else if total_score > entry.score && insert_position == board_size {
                insert_position = i;
            }
            i += 1;
        };
        
        // Insert new entry if within top 100
        if insert_position < 100 {
            // Shift entries down
            if board_size < 100 {
                self.leaderboard_size.write(board_size + 1);
            }
            
            let limit = if board_size > 99 { 99 } else { board_size };
            let mut j = limit;
            while j > insert_position {
                let entry = self.leaderboard.read(j - 1);
                let shifted_entry = LeaderboardEntry {
                    player: entry.player,
                    score: entry.score,
                    rank: j + 1,
                };
                self.leaderboard.write(j, shifted_entry);
                j -= 1;
            };
            
            // Insert new entry
            let new_entry = LeaderboardEntry {
                player,
                score: total_score,
                rank: insert_position + 1,
            };
            self.leaderboard.write(insert_position, new_entry);
            
            self.emit(LeaderboardUpdated { 
                player, 
                new_rank: insert_position + 1, 
                score: total_score 
            });
        }
    }
}