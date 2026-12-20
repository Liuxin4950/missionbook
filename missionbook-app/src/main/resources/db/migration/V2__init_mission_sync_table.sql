-- MissionBook V2: 多设备任务快照同步表 (PostgreSQL)

CREATE TABLE IF NOT EXISTS mission_sync_v1
(
    account_id VARCHAR(128) COLLATE "C" NOT NULL,
    mission_id VARCHAR(128) COLLATE "C" NOT NULL,
    revision   BIGINT                   NOT NULL CHECK (revision > 0),
    payload    JSONB CHECK (jsonb_typeof(payload) = 'object'),
    PRIMARY KEY (account_id, mission_id)
);

COMMENT ON TABLE mission_sync_v1 IS '多设备任务快照同步表（payload 为 NULL 表示删除墓碑）';
COMMENT ON COLUMN mission_sync_v1.account_id IS '所属用户 ID（users.id UUID 字符串，按字节序隔离账号）';
COMMENT ON COLUMN mission_sync_v1.mission_id IS '客户端任务 ID（COLLATE C 保证分页游标字节序稳定）';
COMMENT ON COLUMN mission_sync_v1.revision IS '单调递增版本号（从 1 开始，用于 baseRevision 乐观锁）';
COMMENT ON COLUMN mission_sync_v1.payload IS '任务快照 JSONB（为空表示永久删除墓碑）';
