-- Запускать один раз на заполненной базе: скрипт меняет индексы и представление.
SET search_path TO ins;
DEALLOCATE ALL;

DROP TABLE IF EXISTS pg_temp.old_line, pg_temp.old_result, pg_temp.new_result;
CREATE TEMP TABLE old_line AS SELECT * FROM v_policy_line;

PREPARE unpaid_before AS
SELECT p.policy_no                                        AS "Полис",
       concat_ws(' ', cl.last_name, cl.first_name)        AS "Клиент",
       cl.phone                                           AS "Телефон",
       co.country_name                                    AS "Страна",
       p.start_date                                       AS "Начало",
       vc.premium_rub                                     AS "К оплате, руб.",
       CASE lp.status WHEN 'pending'  THEN 'ожидает оплаты'
                      WHEN 'declined' THEN 'оплата отклонена'
                      ELSE 'оплаты не было' END           AS "Статус оплаты",
       lp.payment_date                                    AS "Дата попытки",
       a.last_name                                        AS "Агент"
FROM policy p
INNER JOIN client cl        ON cl.client_id = p.client_id
INNER JOIN country co       ON co.country_code = p.country_code
INNER JOIN agent a          ON a.agent_id = p.agent_id
INNER JOIN v_policy_cost vc ON vc.policy_id = p.policy_id
LEFT JOIN (
    SELECT DISTINCT ON (policy_id) policy_id, payment_date, status
    FROM payment
    ORDER BY policy_id, payment_date DESC, payment_id DESC
) lp ON lp.policy_id = p.policy_id
WHERE p.start_date BETWEEN DATE '2026-12-01' AND DATE '2026-12-07'
  AND lp.status IS DISTINCT FROM 'paid'
ORDER BY p.start_date, p.policy_no;

CREATE TEMP TABLE old_result AS EXECUTE unpaid_before;

-- Шаг 0. Исходный план
EXPLAIN (ANALYZE, BUFFERS) EXECUTE unpaid_before;

-- Шаг 1. Индексы
CREATE INDEX ix_policy_start_date ON policy (start_date);
CREATE INDEX ix_payment_policy_date
    ON payment (policy_id, payment_date DESC, payment_id DESC);
ANALYZE policy;
ANALYZE payment;

EXPLAIN (ANALYZE, BUFFERS) EXECUTE unpaid_before;

-- Шаг 2. Поиск цены по интервалу действия
CREATE OR REPLACE VIEW v_policy_line AS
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
JOIN (SELECT service_id, price_per_day, valid_from,
             lead(valid_from, 1, DATE 'infinity')
                 OVER (PARTITION BY service_id ORDER BY valid_from) AS valid_to
      FROM service_price) sp
  ON sp.service_id = ps.service_id
 AND p.issue_date >= sp.valid_from
 AND p.issue_date <  sp.valid_to;

EXPLAIN (ANALYZE, BUFFERS) EXECUTE unpaid_before;

-- Шаг 3. Расчёт только для отобранных полисов
PREPARE unpaid_after AS
SELECT p.policy_no                                        AS "Полис",
       concat_ws(' ', cl.last_name, cl.first_name)        AS "Клиент",
       cl.phone                                           AS "Телефон",
       co.country_name                                    AS "Страна",
       p.start_date                                       AS "Начало",
       vc.premium_rub                                     AS "К оплате, руб.",
       CASE lp.status WHEN 'pending'  THEN 'ожидает оплаты'
                      WHEN 'declined' THEN 'оплата отклонена'
                      ELSE 'оплаты не было' END           AS "Статус оплаты",
       lp.payment_date                                    AS "Дата попытки",
       a.last_name                                        AS "Агент"
FROM policy p
INNER JOIN client cl  ON cl.client_id = p.client_id
INNER JOIN country co ON co.country_code = p.country_code
INNER JOIN agent a    ON a.agent_id = p.agent_id
LEFT JOIN LATERAL (
    SELECT pm.payment_date, pm.status
    FROM payment pm
    WHERE pm.policy_id = p.policy_id
    ORDER BY pm.payment_date DESC, pm.payment_id DESC
    LIMIT 1
) lp ON true
CROSS JOIN LATERAL (
    SELECT sum(l.premium_rub) AS premium_rub
    FROM v_policy_line l
    WHERE l.policy_id = p.policy_id
) vc
WHERE p.start_date BETWEEN DATE '2026-12-01' AND DATE '2026-12-07'
  AND lp.status IS DISTINCT FROM 'paid'
ORDER BY p.start_date, p.policy_no;

EXPLAIN (ANALYZE, BUFFERS) EXECUTE unpaid_after;

-- Проверка: в обеих строках должен быть 0
CREATE TEMP TABLE new_result AS EXECUTE unpaid_after;

SELECT 'v_policy_line' AS "Объект",
       (SELECT count(*) FROM (
            (SELECT * FROM old_line EXCEPT ALL SELECT * FROM v_policy_line)
            UNION ALL
            (SELECT * FROM v_policy_line EXCEPT ALL SELECT * FROM old_line)) d) AS "Расхождений"
UNION ALL
SELECT 'запрос 05',
       (SELECT count(*) FROM (
            (SELECT * FROM old_result EXCEPT ALL SELECT * FROM new_result)
            UNION ALL
            (SELECT * FROM new_result EXCEPT ALL SELECT * FROM old_result)) d);
