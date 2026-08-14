CREATE TABLE IF NOT EXISTS `jrmy_characters` (
    `id`          INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `owner`       VARCHAR(64)  NOT NULL,
    `charkey`     VARCHAR(64)  NOT NULL,
    `slot`        TINYINT      NOT NULL,
    `firstname`   VARCHAR(24)  DEFAULT NULL,
    `lastname`    VARCHAR(24)  DEFAULT NULL,
    `dob`         VARCHAR(16)  DEFAULT NULL,
    `gender`      TINYINT      DEFAULT 0,
    `nationality` VARCHAR(48)  DEFAULT NULL,
    `vibe`        VARCHAR(16)  DEFAULT 'rose-hot',
    `emblem`      VARCHAR(16)  DEFAULT 'flower',
    `appearance`  LONGTEXT     DEFAULT NULL,
    `playtime`    INT UNSIGNED NOT NULL DEFAULT 0,
    `last_seen`   TIMESTAMP    NULL DEFAULT NULL,
    `created_at`  TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `owner_slot` (`owner`, `slot`),
    UNIQUE KEY `owner_charkey` (`owner`, `charkey`),
    KEY `charkey` (`charkey`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `jrmy_multichar_slots` (
    `owner` VARCHAR(64) NOT NULL,
    `slots` TINYINT NOT NULL,
    PRIMARY KEY (`owner`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
