-- MissionBook V1: 用户、设备与会话地基 (PostgreSQL)

-- 1. 用户主表
CREATE TABLE IF NOT EXISTS users
(
    id            UUID PRIMARY KEY      DEFAULT gen_random_uuid(),
    email         VARCHAR(255) NOT NULL,
    password_hash VARCHAR(100) NOT NULL,
    nickname      VARCHAR(64),
    role          VARCHAR(20)  NOT NULL DEFAULT 'USER',   -- USER / ADMIN
    status        VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE', -- ACTIVE / DISABLED / DELETED
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at    TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT uk_users_email UNIQUE (email)
);

COMMENT ON TABLE users IS '用户主表';
COMMENT ON COLUMN users.id IS '用户主键（UUID）';
COMMENT ON COLUMN users.email IS '登录邮箱（全局唯一，应用层统一转小写存储）';
COMMENT ON COLUMN users.password_hash IS '密码哈希（BCrypt 密文，不存明文）';
COMMENT ON COLUMN users.nickname IS '用户昵称';
COMMENT ON COLUMN users.role IS '角色：USER-普通用户，ADMIN-平台管理员（预留给未来统一AI平台）';
COMMENT ON COLUMN users.status IS '账号状态：ACTIVE-正常，DISABLED-禁用，DELETED-已注销';
COMMENT ON COLUMN users.created_at IS '创建时间（带时区 UTC）';
COMMENT ON COLUMN users.updated_at IS '更新时间（带时区 UTC）';

-- 2. 设备与同步授权表（守住红线：登录不等于开启同步）
CREATE TABLE IF NOT EXISTS user_devices
(
    id             UUID PRIMARY KEY      DEFAULT gen_random_uuid(),
    user_id        UUID         NOT NULL,
    device_id      VARCHAR(64)  NOT NULL,               -- 客户端首次安装生成的 UUID
    device_name    VARCHAR(100) NOT NULL,               -- 如：张三的 iPhone 16
    platform       VARCHAR(20)  NOT NULL,               -- android / ios / windows / macos / linux / web
    sync_enabled   BOOLEAN      NOT NULL DEFAULT FALSE, -- 红线：新设备默认关闭同步
    last_active_at TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    CONSTRAINT uk_user_devices_user_device UNIQUE (user_id, device_id)
);

CREATE INDEX IF NOT EXISTS idx_user_devices_user_id ON user_devices (user_id);

COMMENT ON TABLE user_devices IS '用户设备与同步授权表';
COMMENT ON COLUMN user_devices.id IS '设备记录主键（UUID）';
COMMENT ON COLUMN user_devices.user_id IS '所属用户 ID（关联 users.id，不建物理外键）';
COMMENT ON COLUMN user_devices.device_id IS '客户端设备唯一标识（首次安装生成的 UUID）';
COMMENT ON COLUMN user_devices.device_name IS '设备名称（如：张三的 iPhone 16）';
COMMENT ON COLUMN user_devices.platform IS '客户端平台：android/ios/windows/macos/linux/web';
COMMENT ON COLUMN user_devices.sync_enabled IS '是否开启云端同步（默认 false，需显式授权）';
COMMENT ON COLUMN user_devices.last_active_at IS '最近活跃时间（带时区 UTC）';
COMMENT ON COLUMN user_devices.created_at IS '首次登录时间（带时区 UTC）';

-- 3. 刷新令牌表（支持多端会话、单端登出与按设备吊销）
CREATE TABLE IF NOT EXISTS refresh_tokens
(
    id         UUID PRIMARY KEY     DEFAULT gen_random_uuid(),
    user_id    UUID        NOT NULL,
    device_id  VARCHAR(64) NOT NULL,
    token_hash VARCHAR(64) NOT NULL, -- 存 Refresh Token 的 SHA-256 哈希
    expires_at TIMESTAMPTZ NOT NULL,
    revoked_at TIMESTAMPTZ,          -- 为空表示有效，非空表示已吊销/已轮换
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uk_refresh_tokens_token_hash UNIQUE (token_hash)
);

CREATE INDEX IF NOT EXISTS idx_refresh_tokens_user_device ON refresh_tokens (user_id, device_id);

COMMENT ON TABLE refresh_tokens IS '会话刷新令牌表（支持多端会话、单端登出与按设备吊销）';
COMMENT ON COLUMN refresh_tokens.id IS '令牌记录主键（UUID）';
COMMENT ON COLUMN refresh_tokens.user_id IS '所属用户 ID（关联 users.id，不建物理外键）';
COMMENT ON COLUMN refresh_tokens.device_id IS '绑定的设备 ID（用于单端登出或吊销指定设备）';
COMMENT ON COLUMN refresh_tokens.token_hash IS 'Refresh Token 的 SHA-256 哈希（全局唯一）';
COMMENT ON COLUMN refresh_tokens.expires_at IS '过期时间（带时区 UTC）';
COMMENT ON COLUMN refresh_tokens.revoked_at IS '吊销时间（为空有效，非空表示已吊销或已轮换）';
COMMENT ON COLUMN refresh_tokens.created_at IS '签发时间（带时区 UTC）';
