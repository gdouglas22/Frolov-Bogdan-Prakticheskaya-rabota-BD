-- Топ-5 стран по премии за 2026 год и их убыточность.
SET search_path TO ins;

WITH country_sales AS (
    SELECT country_code,
           count(DISTINCT policy_id) AS policies,
           sum(premium_rub)          AS premium
    FROM v_policy_line
    WHERE issue_date BETWEEN DATE '2026-01-01' AND DATE '2026-11-30'
    GROUP BY country_code
),
country_claims AS (
    SELECT p.country_code,
           count(*)         AS paid_claims,
           sum(cl.paid_rub) AS paid
    FROM claim cl
    JOIN policy p ON p.policy_id = cl.policy_id
    WHERE p.issue_date BETWEEN DATE '2026-01-01' AND DATE '2026-11-30'
      AND cl.status = 'paid'
    GROUP BY p.country_code
),
portfolio AS (
    SELECT sum(s.premium)                              AS premium,
           sum(coalesce(c.paid, 0)) / sum(s.premium)   AS loss_ratio
    FROM country_sales s
    LEFT JOIN country_claims c USING (country_code)
)
SELECT co.country_name                                  AS "Страна",
       s.policies                                       AS "Полисов",
       s.premium                                        AS "Премия, руб.",
       round(s.premium / s.policies, 2)                 AS "Средний полис, руб.",
       round(100 * s.premium / pf.premium, 1)           AS "Доля, %",
       coalesce(c.paid_claims, 0)                       AS "Выплат",
       round(100 * coalesce(c.paid, 0) / s.premium, 1)  AS "Убыточность, %",
       CASE WHEN coalesce(c.paid, 0) / s.premium > pf.loss_ratio
            THEN 'выше средней'
            ELSE 'не выше средней' END                  AS "Оценка"
FROM country_sales s
CROSS JOIN portfolio pf
JOIN country co            ON co.country_code = s.country_code
LEFT JOIN country_claims c ON c.country_code = s.country_code
ORDER BY s.premium DESC
LIMIT 5;
