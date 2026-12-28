-- MissionBook V6: 统一分域快照同步（彻底下线废弃 mission_sync_v1 与旧整库 sync_snapshots）

DROP TABLE IF EXISTS mission_sync_v1;
DROP TABLE IF EXISTS sync_snapshots;
DELETE FROM sync_files;
DELETE FROM sync_model_config;

CREATE TABLE IF NOT EXISTS sync_domain_snapshots
(
    account_id         VARCHAR(128) COLLATE "C" NOT NULL,
    domain             VARCHAR(32)              NOT NULL
        CHECK (domain IN ('goals', 'tasks', 'records', 'sessions', 'memory', 'analysis')),
    version            BIGINT                   NOT NULL CHECK (version > 0),
    sha256             CHAR(64)                 NOT NULL,
    size               BIGINT                   NOT NULL CHECK (size > 0),
    schema_version     INTEGER                  NOT NULL CHECK (schema_version > 0),
    schema_fingerprint VARCHAR(128)             NOT NULL,
    device_id          VARCHAR(128)             NOT NULL,
    commit_id          VARCHAR(128)             NOT NULL,
    storage_path       TEXT                     NOT NULL,
    created_at         TIMESTAMPTZ              NOT NULL DEFAULT now(),
    PRIMARY KEY (account_id, domain, version),
    UNIQUE (account_id, domain, commit_id)
);

CREATE INDEX IF NOT EXISTS idx_sync_domain_snapshots_commit
    ON sync_domain_snapshots (account_id, commit_id);

COMMENT ON TABLE sync_domain_snapshots IS '按业务域分区的快照版本链：每账号每域独立版本号，支持单事务多域原子提交';
COMMENT ON COLUMN sync_domain_snapshots.account_id IS '所属用户 ID（users.id UUID 字符串，按字节序隔离账号）';
COMMENT ON COLUMN sync_domain_snapshots.domain IS '同步业务域：goals/tasks/records/sessions/memory/analysis';
COMMENT ON COLUMN sync_domain_snapshots.version IS '账号与域内单调递增版本号（从 1 开始，乐观并发控制）';
COMMENT ON COLUMN sync_domain_snapshots.sha256 IS '分域快照 gzip 字节的 SHA-256';
COMMENT ON COLUMN sync_domain_snapshots.size IS '分域快照 gzip 字节数';
COMMENT ON COLUMN sync_domain_snapshots.schema_version IS '客户端 AppDatabase schemaVersion';
COMMENT ON COLUMN sync_domain_snapshots.schema_fingerprint IS '客户端 schemaFingerprint';
COMMENT ON COLUMN sync_domain_snapshots.device_id IS '提交设备稳定编号';
COMMENT ON COLUMN sync_domain_snapshots.commit_id IS '客户端生成的幂等提交编号（单次多域提交共享同一 commit_id）';
COMMENT ON COLUMN sync_domain_snapshots.storage_path IS '相对配置存储目录的快照文件路径';
