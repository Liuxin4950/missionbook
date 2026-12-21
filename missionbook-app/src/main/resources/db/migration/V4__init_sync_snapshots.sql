-- MissionBook V4: 整库快照与内容寻址附件表（PostgreSQL）

CREATE TABLE IF NOT EXISTS sync_snapshots
(
    account_id         VARCHAR(128) COLLATE "C" NOT NULL,
    version            BIGINT                   NOT NULL CHECK (version > 0),
    sha256             CHAR(64)                 NOT NULL,
    size               BIGINT                   NOT NULL CHECK (size > 0),
    schema_version     INTEGER                  NOT NULL CHECK (schema_version > 0),
    schema_fingerprint VARCHAR(128)             NOT NULL,
    device_id          VARCHAR(128)             NOT NULL,
    upload_id          VARCHAR(128)             NOT NULL,
    storage_path       TEXT                     NOT NULL,
    created_at         TIMESTAMPTZ              NOT NULL DEFAULT now(),
    PRIMARY KEY (account_id, version),
    UNIQUE (account_id, upload_id)
);

COMMENT ON TABLE sync_snapshots IS '整库快照版本链：每账号一条版本链，最新版本即 head';
COMMENT ON COLUMN sync_snapshots.account_id IS '所属用户 ID（users.id UUID 字符串，按字节序隔离账号）';
COMMENT ON COLUMN sync_snapshots.version IS '账号内单调递增版本号（从 1 开始，X-Base-Version 乐观并发）';
COMMENT ON COLUMN sync_snapshots.sha256 IS '快照 gzip 字节的 SHA-256';
COMMENT ON COLUMN sync_snapshots.size IS '快照 gzip 字节数';
COMMENT ON COLUMN sync_snapshots.schema_version IS '客户端 AppDatabase schemaVersion';
COMMENT ON COLUMN sync_snapshots.schema_fingerprint IS '客户端 schemaFingerprint，两端必须一致才允许合并';
COMMENT ON COLUMN sync_snapshots.device_id IS '上传设备稳定编号';
COMMENT ON COLUMN sync_snapshots.upload_id IS '客户端生成的幂等上传编号';
COMMENT ON COLUMN sync_snapshots.storage_path IS '相对配置存储目录的快照文件路径';

CREATE TABLE IF NOT EXISTS sync_files
(
    account_id   VARCHAR(128) COLLATE "C" NOT NULL,
    sha256       CHAR(64)                 NOT NULL,
    size         BIGINT                   NOT NULL CHECK (size > 0),
    storage_path TEXT                     NOT NULL,
    created_at   TIMESTAMPTZ              NOT NULL DEFAULT now(),
    PRIMARY KEY (account_id, sha256)
);

COMMENT ON TABLE sync_files IS '同步附件内容寻址存储：附件按 sha256 单独上传下载';
COMMENT ON COLUMN sync_files.account_id IS '所属用户 ID（users.id UUID 字符串）';
COMMENT ON COLUMN sync_files.sha256 IS '附件内容 SHA-256，同时作为服务端内容寻址键';
COMMENT ON COLUMN sync_files.size IS '附件字节数';
COMMENT ON COLUMN sync_files.storage_path IS '相对配置存储目录的附件文件路径';
