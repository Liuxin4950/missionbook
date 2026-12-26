-- 只保留当前模型配置；关闭同步时清空 payload，版本保持递增以拒绝旧请求。
CREATE TABLE sync_model_config
(
    account_id VARCHAR(128) COLLATE "C" PRIMARY KEY,
    enabled BOOLEAN NOT NULL DEFAULT FALSE,
    version BIGINT NOT NULL DEFAULT 0 CHECK (version >= 0),
    payload JSONB,
    CHECK (enabled OR payload IS NULL)
);

COMMENT ON TABLE sync_model_config IS '账号级模型配置同步开关与当前配置，不保留应用层历史版本';
