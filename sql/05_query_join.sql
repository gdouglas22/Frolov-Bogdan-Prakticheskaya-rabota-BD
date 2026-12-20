-- Неоплаченные полисы с началом поездки 1-7 декабря 2026 года.
SET search_path TO ins;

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
