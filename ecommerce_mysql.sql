-- ============================================================
--   E-COMMERCE ORDER MANAGEMENT SYSTEM
--   MySQL Server Version (Ready to Run)
--   Compatible With : MySQL 5.7+ / MySQL 8.0+ / XAMPP / WAMP
--   Tool            : MySQL Workbench / phpMyAdmin / CMD
-- ============================================================
--  HOW TO RUN IN MYSQL WORKBENCH:
--    1. Open MySQL Workbench
--    2. Connect to your local server
--    3. File → Open SQL Script → select this file
--    4. Press CTRL+SHIFT+ENTER  (Run All)
--
--  HOW TO RUN IN CMD / TERMINAL:
--    mysql -u root -p < ecommerce_mysql.sql
--
--  HOW TO RUN IN phpMyAdmin:
--    1. Open phpMyAdmin → Click Import tab
--    2. Choose this file → Click Go
-- ============================================================


-- ============================================================
-- SECTION 0 : CREATE & SELECT DATABASE
-- ============================================================

DROP DATABASE IF EXISTS ecommerce_db;
CREATE DATABASE ecommerce_db;
USE ecommerce_db;

SELECT '>> DATABASE ecommerce_db created successfully.' AS STATUS;


-- ============================================================
-- SECTION 1 : CREATE TABLES
--             Parent tables first → then Child tables
-- ============================================================

-- 1A. CUSTOMERS  (Parent – no FK)
CREATE TABLE customers (
    customer_id   INT            AUTO_INCREMENT PRIMARY KEY,
    name          VARCHAR(100)   NOT NULL,
    email         VARCHAR(100)   NOT NULL UNIQUE,
    phone         VARCHAR(15),
    city          VARCHAR(50),
    created_at    DATETIME       DEFAULT CURRENT_TIMESTAMP
);

-- 1B. PRODUCTS  (Parent – no FK)
CREATE TABLE products (
    product_id    INT            AUTO_INCREMENT PRIMARY KEY,
    product_name  VARCHAR(100)   NOT NULL,
    price         DECIMAL(10,2)  NOT NULL,
    stock_qty     INT            DEFAULT 0,
    category      VARCHAR(50)
);

-- 1C. ORDERS  (Child of CUSTOMERS)
CREATE TABLE orders (
    order_id      INT            AUTO_INCREMENT PRIMARY KEY,
    customer_id   INT            NOT NULL,
    order_date    DATETIME       DEFAULT CURRENT_TIMESTAMP,
    status        VARCHAR(20)    DEFAULT 'PENDING',
    total_amount  DECIMAL(12,2)  DEFAULT 0,
    CONSTRAINT fk_ord_customer   FOREIGN KEY (customer_id)
                                 REFERENCES customers(customer_id),
    CONSTRAINT chk_order_status  CHECK (status IN
        ('PENDING','CONFIRMED','SHIPPED','DELIVERED','CANCELLED'))
);

-- 1D. ORDER_ITEMS  (Child of ORDERS + PRODUCTS)
CREATE TABLE order_items (
    item_id       INT            AUTO_INCREMENT PRIMARY KEY,
    order_id      INT            NOT NULL,
    product_id    INT            NOT NULL,
    quantity      INT            NOT NULL,
    unit_price    DECIMAL(10,2)  NOT NULL,
    CONSTRAINT fk_item_order     FOREIGN KEY (order_id)
                                 REFERENCES orders(order_id),
    CONSTRAINT fk_item_product   FOREIGN KEY (product_id)
                                 REFERENCES products(product_id)
);

-- 1E. INVENTORY_LOG  (Auto-filled by trigger)
CREATE TABLE inventory_log (
    log_id        INT            AUTO_INCREMENT PRIMARY KEY,
    product_id    INT,
    product_name  VARCHAR(100),
    old_qty       INT,
    new_qty       INT,
    changed_at    DATETIME       DEFAULT CURRENT_TIMESTAMP,
    reason        VARCHAR(200)
);

-- 1F. ORDER_AUDIT  (Auto-filled by trigger)
CREATE TABLE order_audit (
    audit_id      INT            AUTO_INCREMENT PRIMARY KEY,
    order_id      INT,
    old_status    VARCHAR(20),
    new_status    VARCHAR(20),
    changed_at    DATETIME       DEFAULT CURRENT_TIMESTAMP
);

SELECT '>> SECTION 1 DONE: All 6 tables created.' AS STATUS;


-- ============================================================
-- SECTION 2 : TRIGGERS
--             MySQL uses DELIMITER to define multi-line triggers
-- ============================================================

DELIMITER $$

DROP TRIGGER IF EXISTS trg_update_stock$$
CREATE TRIGGER trg_update_stock
BEFORE INSERT ON order_items
FOR EACH ROW
BEGIN
    DECLARE v_old_qty    INT;
    DECLARE v_prod_name  VARCHAR(100);

    -- Lock product row to avoid race conditions
    SELECT stock_qty, product_name
    INTO   v_old_qty, v_prod_name
    FROM   products
    WHERE  product_id = NEW.product_id
    FOR UPDATE;

    -- Check stock availability
    IF v_old_qty < NEW.quantity THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT ='ERROR: Not enough stock for product ';
    END IF;

    -- Deduct stock
    UPDATE products
    SET    stock_qty = stock_qty - NEW.quantity
    WHERE  product_id = NEW.product_id;

    -- Log the stock change
    INSERT INTO inventory_log
        (product_id, product_name, old_qty, new_qty, reason)
    VALUES (
        NEW.product_id,
        v_prod_name,
        v_old_qty,
        v_old_qty - NEW.quantity,
        'Deducted for new order item'
    );
END$$

DELIMITER ;


DELIMITER $$
-- 2B. TRIGGER : Log every order status change into order_audit
DROP TRIGGER IF EXISTS trg_order_status_audit$$
CREATE TRIGGER trg_order_status_audit
AFTER UPDATE ON orders
FOR EACH ROW
BEGIN
    IF OLD.status != NEW.status THEN
        INSERT INTO order_audit (order_id, old_status, new_status)
        VALUES (OLD.order_id, OLD.status, NEW.status);
    END IF;
END$$
DELIMITER ;
DELIMITER $$
-- 2C. TRIGGER : Restore stock when an order is cancelled
DROP TRIGGER IF EXISTS trg_restore_stock_on_cancel$$
CREATE TRIGGER trg_restore_stock_on_cancel
AFTER UPDATE ON orders
FOR EACH ROW
BEGIN
    DECLARE v_prod_id   INT;
    DECLARE v_qty       INT;
    DECLARE v_name      VARCHAR(100);
    DECLARE v_old_stock INT;
    DECLARE done        INT DEFAULT FALSE;

    -- Cursor to loop through all items in this order
    DECLARE cur_items CURSOR FOR
        SELECT product_id, quantity FROM order_items
        WHERE order_id = NEW.order_id;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = TRUE;

    -- Only when status changes TO 'CANCELLED'
    IF NEW.status = 'CANCELLED' AND OLD.status != 'CANCELLED' THEN
        OPEN cur_items;
        read_loop: LOOP
            FETCH cur_items INTO v_prod_id, v_qty;
            IF done THEN LEAVE read_loop; END IF;

            -- Get current stock and name before restore
            SELECT stock_qty, product_name INTO v_old_stock, v_name
            FROM products WHERE product_id = v_prod_id;

            -- Restore stock
            UPDATE products
            SET stock_qty = stock_qty + v_qty
            WHERE product_id = v_prod_id;

            -- Log the restore
            INSERT INTO inventory_log
                (product_id, product_name, old_qty, new_qty, reason)
            VALUES (
                v_prod_id, v_name, v_old_stock, v_old_stock + v_qty,
                CONCAT('Stock restored – Order #', NEW.order_id, ' cancelled')
            );
        END LOOP;
        CLOSE cur_items;
    END IF;
END$$

DELIMITER ;

SELECT '>> SECTION 2 DONE: 3 triggers created.' AS STATUS;


-- ============================================================
-- SECTION 3 : STORED PROCEDURES
-- ============================================================

DELIMITER $$

-- 3A. Add a new customer
DROP PROCEDURE IF EXISTS add_customer$$
CREATE PROCEDURE add_customer (
    IN p_name   VARCHAR(100),
    IN p_email  VARCHAR(100),
    IN p_phone  VARCHAR(15),
    IN p_city   VARCHAR(50)
)
BEGIN
    DECLARE EXIT HANDLER FOR 1062
        SELECT CONCAT('ERROR: Email already exists – ', p_email) AS RESULT;

    INSERT INTO customers (name, email, phone, city)
    VALUES (p_name, p_email, p_phone, p_city);

    SELECT CONCAT('Customer added: ', p_name) AS RESULT;
END$$


-- 3B. Add a new product
DROP PROCEDURE IF EXISTS add_product$$
CREATE PROCEDURE add_product (
    IN p_name      VARCHAR(100),
    IN p_price     DECIMAL(10,2),
    IN p_stock     INT,
    IN p_category  VARCHAR(50)
)
BEGIN
    INSERT INTO products (product_name, price, stock_qty, category)
    VALUES (p_name, p_price, p_stock, p_category);

    SELECT CONCAT('Product added: ', p_name) AS RESULT;
END$$


-- 3C. Place an order (customer + product + quantity)
DROP PROCEDURE IF EXISTS place_order$$
CREATE PROCEDURE place_order (
    IN  p_customer_id  INT,
    IN  p_product_id   INT,
    IN  p_quantity     INT,
    OUT p_order_id     INT
)
BEGIN
    DECLARE v_price      DECIMAL(10,2);
    DECLARE v_cust_count INT;

    -- Validate customer
    SELECT COUNT(*) INTO v_cust_count
    FROM customers WHERE customer_id = p_customer_id;

    IF v_cust_count = 0 THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'ERROR: Customer does not exist.';
    END IF;

    -- Get product price
    SELECT price INTO v_price
    FROM products WHERE product_id = p_product_id;

    -- Create order
    INSERT INTO orders (customer_id, status, total_amount)
    VALUES (p_customer_id, 'PENDING', v_price * p_quantity);

    SET p_order_id = LAST_INSERT_ID();

    -- Add order item (trigger fires: stock deducted + logged)
    INSERT INTO order_items (order_id, product_id, quantity, unit_price)
    VALUES (p_order_id, p_product_id, p_quantity, v_price);

    SELECT CONCAT(
        'SUCCESS: Order #', p_order_id,
        ' placed. Total = Rs.', (v_price * p_quantity)
    ) AS RESULT;
END$$


-- 3D. Update order status
DROP PROCEDURE IF EXISTS update_order_status$$
CREATE PROCEDURE update_order_status (
    IN p_order_id    INT,
    IN p_new_status  VARCHAR(20)
)
BEGIN
    DECLARE v_current VARCHAR(20);

    SELECT status INTO v_current
    FROM orders WHERE order_id = p_order_id;

    IF v_current IN ('DELIVERED', 'CANCELLED') THEN
        SELECT CONCAT('ERROR: Cannot update a ', v_current, ' order.') AS RESULT;
    ELSE
        UPDATE orders SET status = p_new_status
        WHERE order_id = p_order_id;

        SELECT CONCAT(
            'Order #', p_order_id,
            ' updated: ', v_current, ' → ', p_new_status
        ) AS RESULT;
    END IF;
END$$


-- 3E. Cancel an order (trigger auto-restores stock)
DROP PROCEDURE IF EXISTS cancel_order$$
CREATE PROCEDURE cancel_order (
    IN p_order_id INT
)
BEGIN
    DECLARE v_status VARCHAR(20);

    SELECT status INTO v_status
    FROM orders WHERE order_id = p_order_id;

    IF v_status = 'DELIVERED' THEN
        SELECT 'ERROR: Cannot cancel a DELIVERED order.' AS RESULT;
    ELSEIF v_status = 'CANCELLED' THEN
        SELECT CONCAT('INFO: Order #', p_order_id, ' is already cancelled.') AS RESULT;
    ELSE
        -- Update status (trigger fires: stock auto-restored + logged)
        UPDATE orders SET status = 'CANCELLED'
        WHERE order_id = p_order_id;

        SELECT CONCAT(
            'Order #', p_order_id, ' cancelled. Stock restored.'
        ) AS RESULT;
    END IF;
END$$

DELIMITER ;

SELECT '>> SECTION 3 DONE: 5 stored procedures created.' AS STATUS;


-- ============================================================
-- SECTION 4 : FUNCTION
-- ============================================================

DELIMITER $$

DROP FUNCTION IF EXISTS get_customer_revenue$$
CREATE FUNCTION get_customer_revenue (
    p_customer_id INT
)
RETURNS DECIMAL(12,2)
DETERMINISTIC
BEGIN
    DECLARE v_total DECIMAL(12,2);

    SELECT IFNULL(SUM(total_amount), 0)
    INTO   v_total
    FROM   orders
    WHERE  customer_id = p_customer_id
    AND    status != 'CANCELLED';

    RETURN v_total;
END$$

DELIMITER ;

SELECT '>> SECTION 4 DONE: Function created.' AS STATUS;


-- ============================================================
-- SECTION 5 : INSERT SAMPLE DATA
--             Customers + Products only (inserted manually)
--             Orders/Items → placed via procedure calls below
--             inventory_log + order_audit → auto by triggers
-- ============================================================

-- 5A. Customers
INSERT INTO customers (name, email, phone, city) VALUES
('Rahul Sharma',  'rahul@gmail.com',  '9876543210', 'Delhi'),
('Priya Singh',   'priya@gmail.com',  '9123456780', 'Mumbai'),
('Amit Verma',    'amit@gmail.com',   '9988776655', 'Pune'),
('Neha Gupta',    'neha@gmail.com',   '9001122334', 'Bangalore'),
('Rohit Mishra',  'rohit@gmail.com',  '9321654870', 'Chennai');

-- 5B. Products
INSERT INTO products (product_name, price, stock_qty, category) VALUES
('Laptop',      55000.00, 20, 'Electronics'),
('Mouse',         500.00, 100,'Electronics'),
('Keyboard',     1200.00,  80,'Electronics'),
('Monitor',     15000.00,  15,'Electronics'),
('USB Hub',       800.00,  60,'Accessories'),
('Webcam',       3500.00,  30,'Electronics'),
('Headphones',   2500.00,  45,'Accessories');

SELECT '>> SECTION 5 DONE: 5 customers + 7 products inserted.' AS STATUS;


-- ============================================================
-- SECTION 6 : PLACE TEST ORDERS USING PROCEDURES
-- ============================================================

-- Rahul (ID 1) orders Laptop (ID 1)
CALL place_order(1, 1, 1, @order_id);

-- Rahul orders 2 x Mouse
CALL place_order(1, 2, 2, @order_id);

-- Priya (ID 2) orders Keyboard
CALL place_order(2, 3, 1, @order_id);

-- Priya orders Monitor
CALL place_order(2, 4, 1, @order_id);

-- Amit (ID 3) orders 3 x USB Hub
CALL place_order(3, 5, 3, @order_id);

-- Neha (ID 4) orders Webcam
CALL place_order(4, 6, 1, @order_id);

-- Rohit (ID 5) orders 2 x Headphones
CALL place_order(5, 7, 2, @order_id);

SELECT '>> SECTION 6 DONE: 7 orders placed.' AS STATUS;


-- ============================================================
-- SECTION 7 : UPDATE ORDER STATUSES
-- ============================================================

-- Rahul's Laptop order → fully delivered
CALL update_order_status(1, 'CONFIRMED');
CALL update_order_status(1, 'SHIPPED');
CALL update_order_status(1, 'DELIVERED');

-- Rahul's Mouse → confirmed
CALL update_order_status(2, 'CONFIRMED');

-- Priya's Keyboard → shipped
CALL update_order_status(3, 'CONFIRMED');
CALL update_order_status(3, 'SHIPPED');

-- Cancel Amit's USB Hub order (stock auto-restored by trigger)
CALL cancel_order(5);

-- Test error: try to update a DELIVERED order
CALL update_order_status(1, 'CANCELLED');

SELECT '>> SECTION 7 DONE: Statuses updated + cancel tested.' AS STATUS;


-- ============================================================
-- SECTION 8 : VIEW ALL TABLES
-- ============================================================

SELECT '===== CUSTOMERS =====' AS '';
SELECT customer_id, name, email, city, created_at FROM customers;

SELECT '===== PRODUCTS (check stock after orders) =====' AS '';
SELECT product_id, product_name, price, stock_qty, category FROM products;

SELECT '===== ORDERS =====' AS '';
SELECT order_id, customer_id, order_date, status, total_amount FROM orders;

SELECT '===== ORDER_ITEMS =====' AS '';
SELECT item_id, order_id, product_id, quantity, unit_price FROM order_items;

SELECT '===== INVENTORY_LOG (auto by trigger) =====' AS '';
SELECT log_id, product_name, old_qty, new_qty, reason, changed_at
FROM inventory_log;

SELECT '===== ORDER_AUDIT (auto by trigger) =====' AS '';
SELECT audit_id, order_id, old_status, new_status, changed_at
FROM order_audit;


-- ============================================================
-- SECTION 9 : REPORTING QUERIES
-- ============================================================

SELECT '===== REPORT 1: Customer + Order Details =====' AS '';
SELECT
    c.name             AS customer_name,
    c.city,
    o.order_id,
    o.status,
    o.total_amount     AS 'Total (Rs.)',
    o.order_date
FROM customers c
JOIN orders o ON c.customer_id = o.customer_id
ORDER BY o.order_id;


SELECT '===== REPORT 2: Full Order + Product Details =====' AS '';
SELECT
    o.order_id,
    c.name              AS customer,
    p.product_name,
    oi.quantity,
    oi.unit_price,
    (oi.quantity * oi.unit_price) AS line_total
FROM orders o
JOIN customers c    ON o.customer_id  = c.customer_id
JOIN order_items oi ON o.order_id     = oi.order_id
JOIN products p     ON oi.product_id  = p.product_id
ORDER BY o.order_id;


SELECT '===== REPORT 3: Revenue Per Customer =====' AS '';
SELECT
    c.customer_id,
    c.name,
    get_customer_revenue(c.customer_id) AS 'Total Revenue (Rs.)'
FROM customers c
ORDER BY 3 DESC;


SELECT '===== REPORT 4: Low Stock Products (< 15 units) =====' AS '';
SELECT product_name, category, stock_qty
FROM products
WHERE stock_qty < 15
ORDER BY stock_qty;


SELECT '===== REPORT 5: Revenue by Category =====' AS '';
SELECT
    p.category,
    COUNT(DISTINCT o.order_id)          AS total_orders,
    SUM(oi.quantity * oi.unit_price)    AS 'Revenue (Rs.)'
FROM order_items oi
JOIN products p ON oi.product_id = p.product_id
JOIN orders   o ON oi.order_id   = o.order_id
WHERE o.status != 'CANCELLED'
GROUP BY p.category
ORDER BY 3 DESC;


SELECT '===== REPORT 6: Order Status Summary =====' AS '';
SELECT
    status,
    COUNT(*)              AS total_orders,
    SUM(total_amount)     AS 'Total Value (Rs.)'
FROM orders
GROUP BY status
ORDER BY total_orders DESC;


-- ============================================================
--   ALL DONE!
--   Your MySQL E-Commerce database is fully set up.
--   Database : ecommerce_db
--   Tables   : customers, products, orders,
--              order_items, inventory_log, order_audit
-- ============================================================
