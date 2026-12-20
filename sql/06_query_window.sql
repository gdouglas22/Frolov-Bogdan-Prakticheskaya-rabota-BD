-- Три лучших агента каждого месяца 2026 года и динамика их продаж.
SET search_path TO ins;

WITH monthly AS (
    SELECT agent_id,
           date_trunc('month', issue_date)::date AS sale_month,
           sum(premium_rub)                      AS premium
    FROM v_policy_line
    WHERE issue_date BETWEEN DATE '2026-01-01' AND DATE '2026-11-30'
    GROUP BY agent_id, date_trunc('month', issue_date)
),
ranked AS (
    SELECT m.*,
           rank()       OVER w_month AS place,
           lag(premium) OVER w_agent AS prev_premium,
           sum(premium) OVER w_agent AS running_total,
           100 * premium
               / sum(premium) OVER (PARTITION BY sale_month) AS share
    FROM monthly m
    WINDOW w_month AS (PARTITION BY sale_month ORDER BY premium DESC),
           w_agent AS (PARTITION BY agent_id ORDER BY sale_month)
)
SELECT to_char(r.sale_month, 'MM.YYYY')           AS "Месяц",
       r.place                                    AS "Место",
       concat_ws(' ', a.last_name, a.first_name)  AS "Агент",
       r.premium                                  AS "Премия, руб.",
       round(r.share, 1)                          AS "Доля, %",
       round(100 * (r.premium - r.prev_premium)
                 / r.prev_premium, 1)             AS "К прошлому месяцу, %",
       r.running_total                            AS "С начала года, руб."
FROM ranked r
JOIN agent a ON a.agent_id = r.agent_id
WHERE r.place <= 3
ORDER BY r.sale_month, r.place;
