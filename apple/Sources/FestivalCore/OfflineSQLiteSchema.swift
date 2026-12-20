// MARK: - Offline schema

/// The normalized WS-1 schema; this literal is snapshot-tested.
public enum OfflineSQLiteSchema {
    public static let ddl = """
    CREATE TABLE domain_state(domain TEXT PRIMARY KEY, position TEXT NOT NULL, publication_id INTEGER, dir_epoch INTEGER, updated_at INTEGER NOT NULL);
    CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
    CREATE TABLE account(ord INTEGER PRIMARY KEY, account_id TEXT NOT NULL UNIQUE, display_name TEXT NOT NULL, name_fold TEXT NOT NULL, shard_key TEXT NOT NULL);
    CREATE INDEX idx_account_name_fold ON account(name_fold);
    CREATE TABLE band(ord INTEGER PRIMARY KEY, band_id BLOB NOT NULL UNIQUE, band_type INTEGER NOT NULL, team_key TEXT NOT NULL, display_name TEXT NOT NULL, name_fold TEXT NOT NULL, shard_key TEXT NOT NULL);
    CREATE INDEX idx_band_type_team ON band(band_type, team_key);
    CREATE INDEX idx_band_name_fold ON band(name_fold);
    CREATE TABLE band_member(band INTEGER NOT NULL REFERENCES band(ord) ON DELETE CASCADE, slot INTEGER NOT NULL, account INTEGER NOT NULL REFERENCES account(ord), PRIMARY KEY(band,slot)) WITHOUT ROWID;
    CREATE TABLE board(id INTEGER PRIMARY KEY, kind INTEGER NOT NULL, song_id TEXT NOT NULL, chart INTEGER NOT NULL, shard_key TEXT NOT NULL, reported_total_entries INTEGER NOT NULL, local_entries INTEGER NOT NULL, show_totals INTEGER NOT NULL, raw_max_score INTEGER, leeway_offsets BLOB, leeway_exact BLOB, UNIQUE(kind,song_id,chart));
    CREATE INDEX idx_board_shard ON board(shard_key);
    CREATE TABLE solo_row(board INTEGER NOT NULL REFERENCES board(id) ON DELETE CASCADE, pos INTEGER NOT NULL, account INTEGER NOT NULL REFERENCES account(ord), rank INTEGER NOT NULL, api_rank INTEGER, score INTEGER NOT NULL, accuracy INTEGER NOT NULL, fl INTEGER NOT NULL, season INTEGER, percentile_e6 INTEGER, PRIMARY KEY(board,pos)) WITHOUT ROWID;
    CREATE TABLE band_row(board INTEGER NOT NULL REFERENCES board(id) ON DELETE CASCADE, pos INTEGER NOT NULL, band INTEGER NOT NULL REFERENCES band(ord), rank INTEGER NOT NULL, score INTEGER NOT NULL, accuracy INTEGER NOT NULL, fl INTEGER NOT NULL, season INTEGER, percentile_e6 INTEGER, PRIMARY KEY(board,pos)) WITHOUT ROWID;
    CREATE TABLE band_row_member(board INTEGER NOT NULL, pos INTEGER NOT NULL, slot INTEGER NOT NULL, account INTEGER NOT NULL REFERENCES account(ord), instrument INTEGER NOT NULL, score INTEGER NOT NULL, accuracy INTEGER NOT NULL, fl INTEGER NOT NULL, season INTEGER, PRIMARY KEY(board,pos,slot), FOREIGN KEY(board,pos) REFERENCES band_row(board,pos) ON DELETE CASCADE) WITHOUT ROWID;
    CREATE TABLE scope(id INTEGER PRIMARY KEY, kind INTEGER NOT NULL, code TEXT NOT NULL, metric INTEGER NOT NULL, shard_key TEXT NOT NULL, UNIQUE(kind,code,metric));
    CREATE TABLE player_stat(domain INTEGER NOT NULL, scope INTEGER NOT NULL, account INTEGER NOT NULL REFERENCES account(ord), rank INTEGER, score INTEGER, pct_e6 INTEGER, fc_count INTEGER, songs_played INTEGER, payload BLOB, shard_key TEXT NOT NULL, PRIMARY KEY(domain,scope,account));
    CREATE INDEX idx_player_stat_account ON player_stat(account,domain);
    CREATE INDEX idx_player_stat_shard ON player_stat(shard_key);
    CREATE TABLE band_stat(domain INTEGER NOT NULL, scope INTEGER NOT NULL, band INTEGER NOT NULL REFERENCES band(ord), rank INTEGER, score INTEGER, pct_e6 INTEGER, fc_count INTEGER, songs_played INTEGER, payload BLOB, shard_key TEXT NOT NULL, PRIMARY KEY(domain,scope,band));
    CREATE INDEX idx_band_stat_band ON band_stat(band,domain);
    CREATE INDEX idx_band_stat_shard ON band_stat(shard_key);
    CREATE TABLE subject(key TEXT PRIMARY KEY, kind INTEGER NOT NULL, position TEXT NOT NULL, publication_id INTEGER NOT NULL, updated_at INTEGER NOT NULL);
    CREATE TABLE subject_score(owner_account_id TEXT NOT NULL, song_id TEXT NOT NULL, instrument INTEGER NOT NULL, api_ord INTEGER NOT NULL, score INTEGER NOT NULL, accuracy INTEGER NOT NULL, fl INTEGER NOT NULL, season INTEGER, rank INTEGER, total_entries INTEGER, percentile REAL, end_time TEXT, last_played_at TEXT, valid_last_played_at TEXT, is_valid INTEGER, valid_score INTEGER, valid_accuracy INTEGER, valid_is_fc INTEGER, valid_stars INTEGER, valid_rank INTEGER, valid_total_entries INTEGER, min_leeway REAL, valid_scores BLOB, PRIMARY KEY(owner_account_id,song_id,instrument));
    CREATE INDEX idx_subject_score_order ON subject_score(owner_account_id,api_ord);
    CREATE TABLE subject_doc(subject_key TEXT NOT NULL, artifact_key TEXT NOT NULL, sha256 TEXT NOT NULL, body BLOB NOT NULL, PRIMARY KEY(subject_key,artifact_key));
    CREATE TABLE subject_rank_history(subject_key TEXT NOT NULL, scope_code TEXT NOT NULL, recorded_at INTEGER NOT NULL, rank INTEGER NOT NULL, score INTEGER, PRIMARY KEY(subject_key,scope_code,recorded_at)) WITHOUT ROWID;
    CREATE TABLE shard(domain TEXT NOT NULL, shard_key TEXT NOT NULL, sha256 TEXT NOT NULL, rows INTEGER NOT NULL, PRIMARY KEY(domain,shard_key)) WITHOUT ROWID;
    """
}
