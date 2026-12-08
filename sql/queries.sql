-- update product prices
UPDATE product
SET current_unit_price = ROUND(current_unit_price * 1.08, 2)
WHERE current_unit_price < 5.00;

-- cancel order
UPDATE invoice
SET status = 'Cancelled' WHERE invoice_no = '536365';

-- check invoice status
SELECT invoice_no, customer_id, status FROM invoice 
WHERE invoice_no = '536365';

-- sales by country
SELECT 
    i.country,
    COUNT(DISTINCT i.invoice_no) AS total_completed_invoices,
    ROUND(SUM(l.quantity * l.unit_price_at_sale), 2) AS total_sales_revenue
FROM invoice i
JOIN invoice_line l ON i.invoice_no = l.invoice_no
WHERE i.status = 'Completed'
GROUP BY i.country
ORDER BY total_sales_revenue DESC;

-- The Guest account pools purchases from multiple shoppers.
WITH customer_spending AS (
    SELECT c.customer_id, COALESCE(SUM(l.quantity * l.unit_price_at_sale), 0) AS customer_spend
    FROM customer c
    LEFT JOIN invoice i ON i.customer_id = c.customer_id AND i.status = 'Completed'
    LEFT JOIN invoice_line l ON l.invoice_no = i.invoice_no
    WHERE c.customer_type = 'Registered'
    GROUP BY c.customer_id
)
SELECT
    c.customer_id,
    c.customer_name,
    c.email,
    c.phone_number,
    c.city,
    c.customer_type,
    c.country,
    ROUND(s.customer_spend, 2) AS customer_total_spend
FROM customer_spending s
JOIN customer c ON c.customer_id = s.customer_id
WHERE s.customer_spend > (SELECT AVG(customer_spend) FROM customer_spending)
ORDER BY customer_total_spend DESC;

-- products outside germany
SELECT 
    p.stock_code,
    p.description,
    p.current_unit_price,
    COUNT(DISTINCT i.country) AS purchasing_countries_count
FROM product p
JOIN invoice_line l ON p.stock_code = l.stock_code
JOIN invoice i ON l.invoice_no = i.invoice_no
WHERE i.status = 'Completed'
GROUP BY p.stock_code
HAVING COUNT(DISTINCT i.country) >= 2
   AND COUNT(*) FILTER (WHERE i.country = 'Germany') = 0
ORDER BY purchasing_countries_count DESC, p.stock_code ASC;
