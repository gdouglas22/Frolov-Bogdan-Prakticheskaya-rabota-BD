-- Повторный запуск удаляет схему ins со всеми данными.
DROP SCHEMA IF EXISTS ins CASCADE;
CREATE SCHEMA ins;
SET search_path TO ins;

CREATE TABLE sex (
    sex_code  smallint    PRIMARY KEY,
    sex_name  varchar(10) NOT NULL UNIQUE,
    CONSTRAINT ck_sex_code CHECK (sex_code IN (1, 2))
);

CREATE TABLE currency (
    currency_code  char(3)     PRIMARY KEY,
    alpha_code     char(3)     NOT NULL UNIQUE,
    currency_name  varchar(60) NOT NULL UNIQUE,
    CONSTRAINT ck_currency_code  CHECK (currency_code ~ '^[0-9]{3}$'),
    CONSTRAINT ck_currency_alpha CHECK (alpha_code ~ '^[A-Z]{3}$')
);

CREATE TABLE currency_rate (
    currency_code  char(3)       NOT NULL REFERENCES currency,
    rate_date      date          NOT NULL,
    rate_rub       numeric(12,4) NOT NULL,
    PRIMARY KEY (currency_code, rate_date),
    CONSTRAINT ck_rate_positive CHECK (rate_rub > 0)
);

CREATE TABLE country (
    country_code   char(3)      PRIMARY KEY,
    country_name   varchar(80)  NOT NULL UNIQUE,
    cost_coef      numeric(4,2) NOT NULL DEFAULT 1.00,
    coverage_coef  numeric(6,2) NOT NULL DEFAULT 100,
    currency_code  char(3)      NOT NULL REFERENCES currency,
    CONSTRAINT ck_country_code  CHECK (country_code ~ '^[0-9]{3}$'),
    CONSTRAINT ck_cost_coef     CHECK (cost_coef BETWEEN 0.50 AND 5.00),
    CONSTRAINT ck_coverage_coef CHECK (coverage_coef > 0)
);

CREATE TABLE service_category (
    category_code  char(3)     PRIMARY KEY,
    category_name  varchar(60) NOT NULL UNIQUE,
    CONSTRAINT ck_category_code CHECK (category_code ~ '^[A-Z]{3}$')
);

CREATE TABLE service (
    service_id     smallint     PRIMARY KEY,
    category_code  char(3)      NOT NULL REFERENCES service_category,
    service_name   varchar(100) NOT NULL UNIQUE
);

CREATE TABLE service_price (
    service_id     smallint      NOT NULL REFERENCES service,
    valid_from     date          NOT NULL,
    price_per_day  numeric(10,2) NOT NULL,
    PRIMARY KEY (service_id, valid_from),
    CONSTRAINT ck_price_positive CHECK (price_per_day > 0)
);

CREATE TABLE client (
    client_id    integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    passport_no  char(9)     NOT NULL UNIQUE,
    last_name    varchar(50) NOT NULL,
    first_name   varchar(50) NOT NULL,
    middle_name  varchar(50),
    birth_date   date        NOT NULL,
    sex_code     smallint    NOT NULL REFERENCES sex,
    phone        varchar(16) NOT NULL,
    CONSTRAINT ck_client_passport CHECK (passport_no ~ '^[0-9]{9}$'),
    CONSTRAINT ck_client_birth    CHECK (birth_date >= DATE '1900-01-01'),
    CONSTRAINT ck_client_phone    CHECK (phone ~ '^\+[0-9]{11,15}$')
);

CREATE TABLE agent (
    agent_id      smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    personnel_no  char(5)     NOT NULL UNIQUE,
    last_name     varchar(50) NOT NULL,
    first_name    varchar(50) NOT NULL,
    middle_name   varchar(50),
    phone         varchar(16) NOT NULL UNIQUE,
    hire_date     date        NOT NULL,
    CONSTRAINT ck_agent_personnel CHECK (personnel_no ~ '^[0-9]{5}$'),
    CONSTRAINT ck_agent_phone     CHECK (phone ~ '^\+[0-9]{11,15}$')
);

CREATE TABLE policy (
    policy_id     integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    policy_no     char(11) NOT NULL UNIQUE,
    client_id     integer  NOT NULL REFERENCES client,
    agent_id      smallint NOT NULL REFERENCES agent,
    country_code  char(3)  NOT NULL REFERENCES country,
    issue_date    date     NOT NULL DEFAULT CURRENT_DATE,
    start_date    date     NOT NULL,
    end_date      date     NOT NULL,
    CONSTRAINT ck_policy_no       CHECK (policy_no ~ '^TS-[0-9]{8}$'),
    CONSTRAINT ck_policy_start    CHECK (start_date >= issue_date),
    CONSTRAINT ck_policy_duration
        CHECK (end_date - start_date + 1 BETWEEN 7 AND 365)
);

CREATE TABLE policy_service (
    policy_id   integer  NOT NULL REFERENCES policy ON DELETE CASCADE,
    service_id  smallint NOT NULL REFERENCES service,
    PRIMARY KEY (policy_id, service_id)
);

CREATE TABLE payment (
    payment_id    integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    policy_id     integer       NOT NULL REFERENCES policy,
    payment_date  date          NOT NULL,
    amount_rub    numeric(12,2) NOT NULL,
    method        varchar(10)   NOT NULL,
    status        varchar(10)   NOT NULL DEFAULT 'pending',
    CONSTRAINT ck_payment_amount CHECK (amount_rub > 0),
    CONSTRAINT ck_payment_method CHECK (method IN ('card', 'sbp', 'cash')),
    CONSTRAINT ck_payment_status CHECK (status IN ('pending', 'paid', 'declined'))
);

-- Успешная оплата у полиса только одна.
CREATE UNIQUE INDEX ux_payment_one_paid
    ON payment (policy_id) WHERE status = 'paid';

CREATE TABLE claim (
    claim_id     integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    policy_id    integer       NOT NULL,
    service_id   smallint      NOT NULL,
    event_date   date          NOT NULL,
    claimed_rub  numeric(12,2) NOT NULL,
    paid_rub     numeric(12,2) NOT NULL DEFAULT 0,
    status       varchar(10)   NOT NULL DEFAULT 'review',
    -- Случай возможен только по услуге, включённой в полис.
    CONSTRAINT fk_claim_policy_service
        FOREIGN KEY (policy_id, service_id)
        REFERENCES policy_service (policy_id, service_id),
    CONSTRAINT ck_claim_claimed CHECK (claimed_rub > 0),
    CONSTRAINT ck_claim_paid    CHECK (paid_rub BETWEEN 0 AND claimed_rub),
    CONSTRAINT ck_claim_status  CHECK (status IN ('review', 'paid', 'refused')),
    CONSTRAINT ck_claim_status_paid CHECK ((status = 'paid') = (paid_rub > 0))
);

CREATE FUNCTION check_claim_date() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    p ins.policy%ROWTYPE;
BEGIN
    SELECT * INTO p FROM ins.policy WHERE policy_id = NEW.policy_id;
    IF FOUND AND NEW.event_date NOT BETWEEN p.start_date AND p.end_date THEN
        RAISE EXCEPTION 'Дата случая % вне срока действия полиса % (% - %)',
            NEW.event_date, p.policy_no, p.start_date, p.end_date
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_claim_date
    BEFORE INSERT OR UPDATE OF policy_id, event_date ON claim
    FOR EACH ROW EXECUTE FUNCTION check_claim_date();

CREATE VIEW v_policy_line AS
SELECT p.policy_id,
       ps.service_id,
       p.country_code,
       p.agent_id,
       p.issue_date,
       p.end_date - p.start_date + 1 AS days_cnt,
       sp.price_per_day,
       c.cost_coef,
       round(sp.price_per_day * (p.end_date - p.start_date + 1)
             * c.cost_coef, 2) AS premium_rub
FROM policy p
JOIN country c         ON c.country_code = p.country_code
JOIN policy_service ps ON ps.policy_id = p.policy_id
JOIN service_price sp  ON sp.service_id = ps.service_id
                      AND sp.valid_from = (SELECT max(x.valid_from)
                                           FROM service_price x
                                           WHERE x.service_id = ps.service_id
                                             AND x.valid_from <= p.issue_date);

CREATE VIEW v_policy_cost AS
SELECT l.policy_id,
       sum(l.premium_rub)                              AS premium_rub,
       round(sum(l.premium_rub) * c.coverage_coef, 2)  AS coverage_rub,
       round(sum(l.premium_rub) * c.coverage_coef
             / r.rate_rub, 2)                          AS coverage_cur,
       cur.alpha_code                                  AS coverage_currency
FROM v_policy_line l
JOIN country c       ON c.country_code = l.country_code
JOIN currency cur    ON cur.currency_code = c.currency_code
JOIN currency_rate r ON r.currency_code = c.currency_code
                    AND r.rate_date = l.issue_date
GROUP BY l.policy_id, c.coverage_coef, r.rate_rub, cur.alpha_code;
