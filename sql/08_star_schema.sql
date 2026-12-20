-- Повторный запуск удаляет и заново заполняет схему dwh.
DROP SCHEMA IF EXISTS dwh CASCADE;
CREATE SCHEMA dwh;

CREATE TABLE dwh.dim_date (
    date_key    integer     PRIMARY KEY,
    full_date   date        NOT NULL UNIQUE,
    year_no     smallint    NOT NULL,
    quarter_no  smallint    NOT NULL CHECK (quarter_no BETWEEN 1 AND 4),
    month_no    smallint    NOT NULL CHECK (month_no BETWEEN 1 AND 12),
    month_name  varchar(10) NOT NULL,
    is_weekend  boolean     NOT NULL
);

CREATE TABLE dwh.dim_client (
    client_key  integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    client_id   integer      NOT NULL UNIQUE,
    full_name   varchar(152) NOT NULL,
    sex_name    varchar(10)  NOT NULL,
    birth_date  date         NOT NULL
);

CREATE TABLE dwh.dim_country (
    country_key     smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    country_code    char(3)      NOT NULL UNIQUE,
    country_name    varchar(80)  NOT NULL,
    cost_coef       numeric(4,2) NOT NULL,
    currency_alpha  char(3)      NOT NULL,
    currency_name   varchar(60)  NOT NULL
);

CREATE TABLE dwh.dim_service (
    service_key    smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_id     smallint     NOT NULL UNIQUE,
    service_name   varchar(100) NOT NULL,
    category_name  varchar(60)  NOT NULL
);

CREATE TABLE dwh.dim_agent (
    agent_key     smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    personnel_no  char(5)      NOT NULL UNIQUE,
    full_name     varchar(152) NOT NULL,
    hire_date     date         NOT NULL
);

CREATE TABLE dwh.fact_policy_sales (
    policy_no       char(11)      NOT NULL,
    service_key     smallint      NOT NULL REFERENCES dwh.dim_service,
    issue_date_key  integer       NOT NULL REFERENCES dwh.dim_date,
    start_date_key  integer       NOT NULL REFERENCES dwh.dim_date,
    client_key      integer       NOT NULL REFERENCES dwh.dim_client,
    country_key     smallint      NOT NULL REFERENCES dwh.dim_country,
    agent_key       smallint      NOT NULL REFERENCES dwh.dim_agent,
    days_cnt        smallint      NOT NULL CHECK (days_cnt >= 7),
    premium_rub     numeric(12,2) NOT NULL CHECK (premium_rub > 0),
    claim_cnt       smallint      NOT NULL DEFAULT 0 CHECK (claim_cnt >= 0),
    claim_paid_rub  numeric(12,2) NOT NULL DEFAULT 0 CHECK (claim_paid_rub >= 0),
    PRIMARY KEY (policy_no, service_key)
);

INSERT INTO dwh.dim_date
SELECT to_char(d, 'YYYYMMDD')::int, d::date,
       extract(year FROM d), extract(quarter FROM d), extract(month FROM d),
       (ARRAY['январь', 'февраль', 'март', 'апрель', 'май', 'июнь', 'июль',
              'август', 'сентябрь', 'октябрь', 'ноябрь', 'декабрь'])
           [extract(month FROM d)::int],
       extract(isodow FROM d) >= 6
FROM generate_series(TIMESTAMP '2024-01-01', TIMESTAMP '2027-12-31',
                     INTERVAL '1 day') AS d;

INSERT INTO dwh.dim_client (client_id, full_name, sex_name, birth_date)
SELECT c.client_id, concat_ws(' ', c.last_name, c.first_name, c.middle_name),
       s.sex_name, c.birth_date
FROM ins.client c JOIN ins.sex s USING (sex_code) ORDER BY c.client_id;

INSERT INTO dwh.dim_country
       (country_code, country_name, cost_coef, currency_alpha, currency_name)
SELECT c.country_code, c.country_name, c.cost_coef,
       cur.alpha_code, cur.currency_name
FROM ins.country c
JOIN ins.currency cur USING (currency_code)
ORDER BY c.country_code;

INSERT INTO dwh.dim_service (service_id, service_name, category_name)
SELECT s.service_id, s.service_name, sc.category_name
FROM ins.service s
JOIN ins.service_category sc USING (category_code)
ORDER BY s.service_id;

INSERT INTO dwh.dim_agent (personnel_no, full_name, hire_date)
SELECT personnel_no, concat_ws(' ', last_name, first_name, middle_name), hire_date
FROM ins.agent ORDER BY personnel_no;

INSERT INTO dwh.fact_policy_sales
SELECT p.policy_no, ds.service_key,
       to_char(p.issue_date, 'YYYYMMDD')::int,
       to_char(p.start_date, 'YYYYMMDD')::int,
       dc.client_key, dco.country_key, da.agent_key,
       l.days_cnt, l.premium_rub,
       coalesce(cl.claim_cnt, 0), coalesce(cl.paid_rub, 0)
FROM ins.v_policy_line l
JOIN ins.policy p        ON p.policy_id = l.policy_id
JOIN ins.agent a         ON a.agent_id = p.agent_id
JOIN dwh.dim_service ds  ON ds.service_id = l.service_id
JOIN dwh.dim_client dc   ON dc.client_id = p.client_id
JOIN dwh.dim_country dco ON dco.country_code = p.country_code
JOIN dwh.dim_agent da    ON da.personnel_no = a.personnel_no
LEFT JOIN (SELECT policy_id, service_id,
                  count(*) AS claim_cnt, sum(paid_rub) AS paid_rub
           FROM ins.claim
           GROUP BY policy_id, service_id) cl
       ON cl.policy_id = l.policy_id AND cl.service_id = l.service_id;

ANALYZE dwh.dim_date;
ANALYZE dwh.dim_client;
ANALYZE dwh.dim_country;
ANALYZE dwh.dim_service;
ANALYZE dwh.dim_agent;
ANALYZE dwh.fact_policy_sales;

-- Сверка с исходной БД: строки должны совпасть
SELECT 'ins'                                AS "Источник",
       count(*)                             AS "Строк",
       sum(premium_rub)                     AS "Премия, руб.",
       (SELECT count(*) FROM ins.claim)     AS "Случаев",
       (SELECT sum(paid_rub) FROM ins.claim) AS "Выплаты, руб."
FROM ins.v_policy_line
UNION ALL
SELECT 'dwh', count(*), sum(premium_rub), sum(claim_cnt), sum(claim_paid_rub)
FROM dwh.fact_policy_sales;

-- Премия и убыточность по категориям услуг и годам
SELECT s.category_name        AS "Категория",
       d.year_no              AS "Год",
       count(*)               AS "Продано услуг",
       sum(f.premium_rub)     AS "Премия, руб.",
       sum(f.claim_paid_rub)  AS "Выплаты, руб.",
       round(100 * sum(f.claim_paid_rub)
                 / sum(f.premium_rub), 1) AS "Убыточность, %"
FROM dwh.fact_policy_sales f
JOIN dwh.dim_service s ON s.service_key = f.service_key
JOIN dwh.dim_date d    ON d.date_key = f.issue_date_key
GROUP BY s.category_name, d.year_no
ORDER BY s.category_name, d.year_no;
