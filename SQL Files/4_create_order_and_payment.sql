USE OnlineStoreDB;
-- Run AFTER online_store_Schema.sql and insert_value.sql (fresh data), ONCE per fresh load.
-- Workbench: Query menu -> enable "Continue on SQL Script Errors" (some blocks must show an error).
-- Run all blocks in the SAME SQL tab / connection (Part 4 and Part 6 use @order_ok from Part 1;
-- Part 1B and Part 3G use the temporary table tmp_cart).
ROLLBACK;  -- close any transaction left open by a previous run

-- ============================================================================
-- PART 1: CREATE ORDER (VALID -> COMMIT)
-- Covers: Product & stock check, row locking (FOR UPDATE), price & shipping
--         snapshot at order time, stock deduction, and COMMIT.
-- ============================================================================

-- BLOCK 1.1: BEFORE (screenshot)
SELECT ProductID, ProductName, UnitPrice, StockQty, IsActive
FROM Products
WHERE ProductID = 4;

SELECT CustomerID, Address, City
FROM CustomerProfiles
WHERE CustomerID = 10;

SELECT COUNT(*) AS orders_before FROM Orders;
SELECT COUNT(*) AS items_before  FROM OrderItems;


-- BLOCK 1.2: TRANSACTION (select all of Block 1.2 & Execute)
START TRANSACTION;

SET @cust_id = 10;
SET @emp_id  = 4;
SET @prod_id = 4;
SET @qty     = 2;

-- Reset the variables first (SELECT ... INTO keeps the OLD value when no row is found)
SET @curr_price = NULL, @curr_stock = NULL, @is_active = NULL;
SET @ship_addr = NULL, @ship_city = NULL;

-- Lock product row to protect stock updates from concurrency conflicts
SELECT UnitPrice, StockQty, IsActive
INTO @curr_price, @curr_stock, @is_active
FROM Products
WHERE ProductID = @prod_id
FOR UPDATE;

-- Fetch shipping snapshot from CustomerProfiles
SELECT Address, City
INTO @ship_addr, @ship_city
FROM CustomerProfiles
WHERE CustomerID = @cust_id;

-- Insert order only if all validations pass
INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
SELECT @cust_id, @emp_id, NOW(), 'Pending', @ship_addr, @ship_city
FROM DUAL
WHERE @qty > 0
  AND @curr_price IS NOT NULL
  AND @is_active = 1
  AND @curr_stock >= @qty
  AND @ship_addr IS NOT NULL AND CHAR_LENGTH(TRIM(@ship_addr)) > 0
  AND @ship_city IS NOT NULL AND CHAR_LENGTH(TRIM(@ship_city)) > 0;

SET @order_id = IF(ROW_COUNT() > 0, LAST_INSERT_ID(), NULL);

-- Insert order line with price snapshot
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
SELECT @order_id, @prod_id, @qty, @curr_price
FROM DUAL
WHERE @order_id IS NOT NULL;

SET @item_inserted = ROW_COUNT();

-- Reserve stock
UPDATE Products
SET StockQty = StockQty - @qty
WHERE ProductID = @prod_id
  AND IsActive = 1
  AND StockQty >= @qty
  AND @item_inserted = 1;

SET @stock_updated = ROW_COUNT();

SELECT
    @order_id      AS order_id,
    @item_inserted AS item_inserted,
    @stock_updated AS stock_updated;


-- BLOCK 1.3: COMMIT (run alone after verifying 1 & 1 above)
COMMIT;


-- BLOCK 1.4: AFTER COMMIT (screenshot)
SELECT * FROM Orders     WHERE OrderID = @order_id;
SELECT * FROM OrderItems WHERE OrderID = @order_id;
SELECT ProductID, ProductName, UnitPrice, StockQty FROM Products WHERE ProductID = @prod_id;
SELECT COUNT(*) AS orders_after FROM Orders;
SELECT COUNT(*) AS items_after  FROM OrderItems;

SET @order_ok = @order_id;


-- ============================================================================
-- PART 1B: CREATE ORDER WITH SEVERAL PRODUCTS (VALID -> COMMIT)
-- Covers: an order with 3 lines, all requested products locked (FOR UPDATE),
--         ALL lines validated before anything is saved, price snapshot per line,
--         stock reserved for every product in the same transaction.
-- Customer 5, products 2 (x1), 6 (x2), 8 (x1)  ->  total = 450 + 2*250 + 1600 = 2550
-- ============================================================================

-- BLOCK 1B.1: BEFORE (screenshot)
SELECT ProductID, ProductName, UnitPrice, StockQty, IsActive
FROM Products
WHERE ProductID IN (2, 6, 8);

SELECT CustomerID, Address, City
FROM CustomerProfiles
WHERE CustomerID = 5;

SELECT COUNT(*) AS orders_before_multi FROM Orders;
SELECT COUNT(*) AS items_before_multi  FROM OrderItems;


-- BLOCK 1B.2: TRANSACTION (select all of Block 1B.2 & Execute)
START TRANSACTION;

SET @m_cust_id = 5;
SET @m_emp_id  = 5;

-- The cart = the products and quantities the customer asked for
DROP TEMPORARY TABLE IF EXISTS tmp_cart;
CREATE TEMPORARY TABLE tmp_cart (pid INT, qty INT);
INSERT INTO tmp_cart (pid, qty) VALUES (2, 1), (6, 2), (8, 1);

-- Lock every requested product row to protect stock updates from concurrency conflicts
SELECT p.ProductID, p.ProductName, p.StockQty
FROM Products p
JOIN tmp_cart c ON c.pid = p.ProductID
ORDER BY p.ProductID
FOR UPDATE OF p;

-- Validate ALL lines before saving anything
SET @m_addr = NULL, @m_city = NULL;

SELECT COUNT(*), COUNT(DISTINCT pid) INTO @m_req_lines, @m_distinct_lines
FROM tmp_cart;

SELECT COUNT(*) INTO @m_ok_lines
FROM tmp_cart c
JOIN Products p ON p.ProductID = c.pid
WHERE c.qty > 0 AND p.IsActive = 1 AND p.StockQty >= c.qty;

SELECT Address, City INTO @m_addr, @m_city
FROM CustomerProfiles
WHERE CustomerID = @m_cust_id;

-- Insert the order only if the cart is not empty, has no repeated product,
-- every line is valid (product exists, active, enough stock) and the customer has an address
INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
SELECT @m_cust_id, @m_emp_id, NOW(), 'Pending', @m_addr, @m_city
FROM DUAL
WHERE @m_req_lines > 0
  AND @m_req_lines = @m_distinct_lines
  AND @m_req_lines = @m_ok_lines
  AND @m_addr IS NOT NULL AND CHAR_LENGTH(TRIM(@m_addr)) > 0
  AND @m_city IS NOT NULL AND CHAR_LENGTH(TRIM(@m_city)) > 0;

SET @m_order_id = IF(ROW_COUNT() > 0, LAST_INSERT_ID(), NULL);

-- Insert all order lines with the price snapshot
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
SELECT @m_order_id, p.ProductID, c.qty, p.UnitPrice
FROM tmp_cart c
JOIN Products p ON p.ProductID = c.pid
WHERE @m_order_id IS NOT NULL;

SET @m_items_inserted = ROW_COUNT();

-- Reserve stock for every product
UPDATE Products p
JOIN tmp_cart c ON c.pid = p.ProductID
SET p.StockQty = p.StockQty - c.qty
WHERE @m_order_id IS NOT NULL
  AND @m_items_inserted = @m_req_lines;

SET @m_stock_updated = ROW_COUNT();

SELECT
    @m_order_id       AS order_id,
    @m_req_lines      AS lines_requested,
    @m_items_inserted AS lines_inserted,
    @m_stock_updated  AS products_updated;


-- BLOCK 1B.3: COMMIT (run alone after verifying 3, 3 and 3 above)
COMMIT;
DROP TEMPORARY TABLE IF EXISTS tmp_cart;


-- BLOCK 1B.4: AFTER COMMIT (screenshot)
SELECT * FROM Orders     WHERE OrderID = @m_order_id;
SELECT * FROM OrderItems WHERE OrderID = @m_order_id;
SELECT ProductID, ProductName, UnitPrice, StockQty FROM Products WHERE ProductID IN (2, 6, 8);
SELECT COUNT(*) AS orders_after_multi FROM Orders;
SELECT COUNT(*) AS items_after_multi  FROM OrderItems;


-- ============================================================================
-- PART 2: PROBLEM MIDWAY IN CREATE ORDER -> FULL ROLLBACK
-- Covers: Insufficient stock (Product 14 has StockQty = 3, requesting 10)
--         causes full ROLLBACK undoing Order & OrderItems completely.
-- ============================================================================

-- BLOCK 2.1: BEFORE (screenshot)
SELECT ProductID, ProductName, UnitPrice, StockQty, IsActive
FROM Products
WHERE ProductID = 14;

SELECT COUNT(*) AS orders_before_rb FROM Orders;
SELECT COUNT(*) AS items_before_rb  FROM OrderItems;


-- BLOCK 2.2: TRANSACTION WITH INSUFFICIENT STOCK (select all & Execute)
START TRANSACTION;

SET @rb_cust_id = 10;
SET @rb_emp_id  = 4;
SET @rb_prod_id = 14;
SET @rb_qty     = 10;

SET @rb_price = NULL, @rb_addr = NULL, @rb_city = NULL;

SELECT UnitPrice INTO @rb_price
FROM Products
WHERE ProductID = @rb_prod_id
FOR UPDATE;

SELECT Address, City INTO @rb_addr, @rb_city
FROM CustomerProfiles
WHERE CustomerID = @rb_cust_id;

INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
VALUES (@rb_cust_id, @rb_emp_id, NOW(), 'Pending', @rb_addr, @rb_city);

SET @rb_order_id = LAST_INSERT_ID();

INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
VALUES (@rb_order_id, @rb_prod_id, @rb_qty, @rb_price);

SET @rb_item_inserted = ROW_COUNT();

UPDATE Products
SET StockQty = StockQty - @rb_qty
WHERE ProductID = @rb_prod_id
  AND IsActive = 1
  AND StockQty >= @rb_qty;

SET @rb_stock_updated = ROW_COUNT();

SELECT
    @rb_order_id      AS rb_order_id,
    @rb_item_inserted AS rb_item_inserted,
    @rb_stock_updated AS rb_stock_updated,
    IF(@rb_stock_updated = 0, 'PROBLEM: not enough stock -> run ROLLBACK (Block 2.3)', 'OK -> COMMIT') AS decision;


-- BLOCK 2.3: FULL ROLLBACK (run alone when @rb_stock_updated = 0)
ROLLBACK;


-- BLOCK 2.4: AFTER FULL ROLLBACK (screenshot)
SELECT * FROM Orders     WHERE OrderID = @rb_order_id;
SELECT * FROM OrderItems WHERE OrderID = @rb_order_id;
SELECT ProductID, ProductName, StockQty FROM Products WHERE ProductID = 14;
SELECT COUNT(*) AS orders_after_rb FROM Orders;
SELECT COUNT(*) AS items_after_rb  FROM OrderItems;


-- ============================================================================
-- PART 2B: SEVERAL PRODUCTS, PROBLEM ON THE LAST PRODUCT -> FULL ROLLBACK
-- Covers: lines 1 and 2 are saved and their stock is already reduced, then line 3
--         (product 14: StockQty = 3, requesting 10) fails -> ROLLBACK undoes the order,
--         ALL its lines and the stock already reduced for products 2 and 6.
-- ============================================================================

-- BLOCK 2B.1: BEFORE (screenshot)
SELECT ProductID, ProductName, StockQty, IsActive
FROM Products
WHERE ProductID IN (2, 6, 14);

SELECT COUNT(*) AS orders_before_rb2 FROM Orders;
SELECT COUNT(*) AS items_before_rb2  FROM OrderItems;


-- BLOCK 2B.2: TRANSACTION, LINE 3 HAS NOT ENOUGH STOCK (select all & Execute)
START TRANSACTION;

SET @r_cust_id = 10;
SET @r_emp_id  = 4;
SET @r_addr = NULL, @r_city = NULL;

SELECT Address, City INTO @r_addr, @r_city
FROM CustomerProfiles
WHERE CustomerID = @r_cust_id;

-- Lock the three products
SELECT ProductID, StockQty
FROM Products
WHERE ProductID IN (2, 6, 14)
ORDER BY ProductID
FOR UPDATE;

INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
VALUES (@r_cust_id, @r_emp_id, NOW(), 'Pending', @r_addr, @r_city);

SET @r_order_id = LAST_INSERT_ID();

-- Line 1: product 2, quantity 1
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
SELECT @r_order_id, ProductID, 1, UnitPrice FROM Products WHERE ProductID = 2;

UPDATE Products SET StockQty = StockQty - 1
WHERE ProductID = 2 AND IsActive = 1 AND StockQty >= 1;
SET @r_line1 = ROW_COUNT();

-- Line 2: product 6, quantity 2
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
SELECT @r_order_id, ProductID, 2, UnitPrice FROM Products WHERE ProductID = 6;

UPDATE Products SET StockQty = StockQty - 2
WHERE ProductID = 6 AND IsActive = 1 AND StockQty >= 2;
SET @r_line2 = ROW_COUNT();

-- Line 3: product 14, quantity 10 (only 3 in stock) -> the stock update changes 0 rows
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
SELECT @r_order_id, ProductID, 10, UnitPrice FROM Products WHERE ProductID = 14;

UPDATE Products SET StockQty = StockQty - 10
WHERE ProductID = 14 AND IsActive = 1 AND StockQty >= 10;
SET @r_line3 = ROW_COUNT();

SELECT
    @r_order_id AS rb2_order_id,
    @r_line1    AS line1_stock_updated,
    @r_line2    AS line2_stock_updated,
    @r_line3    AS line3_stock_updated,
    IF(@r_line1 = 1 AND @r_line2 = 1 AND @r_line3 = 1,
       'OK -> COMMIT',
       'PROBLEM: not enough stock on line 3 -> run ROLLBACK (Block 2B.3)') AS decision;

-- State INSIDE the transaction (screenshot): stock of products 2 and 6 is already reduced
SELECT ProductID, StockQty FROM Products WHERE ProductID IN (2, 6, 14);
SELECT COUNT(*) AS lines_of_this_order FROM OrderItems WHERE OrderID = @r_order_id;


-- BLOCK 2B.3: FULL ROLLBACK (run alone when line3_stock_updated = 0)
ROLLBACK;


-- BLOCK 2B.4: AFTER FULL ROLLBACK (screenshot) - identical to Block 2B.1
SELECT * FROM Orders     WHERE OrderID = @r_order_id;
SELECT * FROM OrderItems WHERE OrderID = @r_order_id;
SELECT ProductID, ProductName, StockQty FROM Products WHERE ProductID IN (2, 6, 14);
SELECT COUNT(*) AS orders_after_rb2 FROM Orders;
SELECT COUNT(*) AS items_after_rb2  FROM OrderItems;


-- ============================================================================
-- PART 3: REJECT ORDER VIOLATIONS (EMPTY ORDER, INACTIVE PRODUCT, MISSING PRODUCT,
--         NO SHIPPING ADDRESS, SAME PRODUCT TWICE, INSUFFICIENT STOCK)
-- Every block shows "REJECTED" (0 rows inserted) or a database error. Nothing is saved.
-- ============================================================================

-- BLOCK 3.0: BEFORE ALL REJECTION TESTS (screenshot)
SELECT (SELECT COUNT(*) FROM Orders)     AS orders_before_rejects,
       (SELECT COUNT(*) FROM OrderItems) AS items_before_rejects,
       (SELECT SUM(StockQty) FROM Products) AS total_stock_before_rejects;


-- BLOCK 3A.1: REJECT EMPTY ORDER - no items at all (screenshot result)
START TRANSACTION;

SET @item_count = 0;   -- the customer sent an order with no items

INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
SELECT 10, 4, NOW(), 'Pending', Address, City
FROM CustomerProfiles
WHERE CustomerID = 10
  AND @item_count > 0;

SELECT ROW_COUNT() AS empty_order_inserted,
       IF(ROW_COUNT() = 0, 'REJECTED: empty order', 'INSERTED') AS result;
ROLLBACK;


-- BLOCK 3A.2: REJECT ZERO QUANTITY (screenshot result)
START TRANSACTION;

SET @empty_qty = 0;

INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
SELECT 10, 4, NOW(), 'Pending', Address, City
FROM CustomerProfiles
WHERE CustomerID = 10
  AND @empty_qty > 0;

SELECT ROW_COUNT() AS zero_qty_order_inserted,
       IF(ROW_COUNT() = 0, 'REJECTED: quantity must be greater than 0', 'INSERTED') AS result;
ROLLBACK;


-- BLOCK 3B.1: BEFORE INACTIVE PRODUCT TEST (screenshot)
SELECT ProductID, ProductName, StockQty, IsActive
FROM Products
WHERE ProductID = 16;

SELECT COUNT(*) AS orders_before_inactive FROM Orders;


-- BLOCK 3B.2: REJECT INACTIVE PRODUCT ORDER (screenshot result)
START TRANSACTION;

INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
SELECT 10, 4, NOW(), 'Pending', cp.Address, cp.City
FROM CustomerProfiles cp
JOIN Products p ON p.ProductID = 16
WHERE cp.CustomerID = 10
  AND p.IsActive = 1
  AND p.StockQty >= 1;

SELECT ROW_COUNT() AS inactive_product_order_inserted,
       IF(ROW_COUNT() = 0, 'REJECTED: product is inactive', 'INSERTED') AS result;
ROLLBACK;


-- BLOCK 3B.3: AFTER INACTIVE PRODUCT TEST (screenshot)
SELECT COUNT(*) AS orders_after_inactive FROM Orders;


-- BLOCK 3C: REJECT A PRODUCT THAT DOES NOT EXIST (screenshot result)
START TRANSACTION;

SET @np_id = 999;
SET @np_price = NULL;

SELECT UnitPrice INTO @np_price FROM Products WHERE ProductID = @np_id FOR UPDATE;

INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
SELECT 10, 4, NOW(), 'Pending', Address, City
FROM CustomerProfiles
WHERE CustomerID = 10
  AND @np_price IS NOT NULL;

SELECT ROW_COUNT() AS missing_product_order_inserted,
       IF(ROW_COUNT() = 0, 'REJECTED: product does not exist', 'INSERTED') AS result;
ROLLBACK;


-- BLOCK 3D: REJECT A CUSTOMER WITHOUT A SHIPPING ADDRESS (screenshot result)
-- A temporary customer 9999 is created with an empty profile and removed at the end.
INSERT INTO Customers (CustomerID, FirstName, LastName, Email) VALUES (9999, 'No', 'Address', 'noaddress9999@mail.com');
INSERT INTO CustomerProfiles (CustomerID) VALUES (9999);

START TRANSACTION;

INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
SELECT 9999, 4, NOW(), 'Pending', Address, City
FROM CustomerProfiles
WHERE CustomerID = 9999
  AND Address IS NOT NULL AND CHAR_LENGTH(TRIM(Address)) > 0
  AND City IS NOT NULL AND CHAR_LENGTH(TRIM(City)) > 0;

SELECT ROW_COUNT() AS no_address_order_inserted,
       IF(ROW_COUNT() = 0, 'REJECTED: customer has no shipping address', 'INSERTED') AS result;
ROLLBACK;

DELETE FROM Customers WHERE CustomerID = 9999;   -- removes the temporary customer and its profile
ALTER TABLE Customers AUTO_INCREMENT = 13;       -- next real customer gets ID 13, not 10000


-- BLOCK 3E: REJECT THE SAME PRODUCT TWICE IN ONE ORDER
-- EXPECTED ERROR 1062 (duplicate PRIMARY KEY OrderID + ProductID) on the second line (screenshot the error)
START TRANSACTION;

INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
SELECT 10, 4, NOW(), 'Pending', Address, City FROM CustomerProfiles WHERE CustomerID = 10;

SET @dup_order_id = LAST_INSERT_ID();

INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice) VALUES (@dup_order_id, 4, 1, 2200);
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice) VALUES (@dup_order_id, 4, 2, 2200);   -- <- rejected

ROLLBACK;


-- BLOCK 3G: REJECT INSUFFICIENT STOCK IN A SEVERAL-PRODUCT ORDER (screenshot result)
-- Cart: product 2 (x1, enough stock) and product 14 (x10, stock is 3). Validation fails -> no order at all.
START TRANSACTION;

DROP TEMPORARY TABLE IF EXISTS tmp_cart;
CREATE TEMPORARY TABLE tmp_cart (pid INT, qty INT);
INSERT INTO tmp_cart (pid, qty) VALUES (2, 1), (14, 10);

SELECT COUNT(*) INTO @g_req FROM tmp_cart;

SELECT COUNT(*) INTO @g_ok
FROM tmp_cart c
JOIN Products p ON p.ProductID = c.pid
WHERE c.qty > 0 AND p.IsActive = 1 AND p.StockQty >= c.qty;

INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
SELECT 10, 4, NOW(), 'Pending', Address, City
FROM CustomerProfiles
WHERE CustomerID = 10
  AND @g_req > 0
  AND @g_req = @g_ok;

SELECT ROW_COUNT() AS insufficient_stock_order_inserted,
       @g_req AS lines_requested, @g_ok AS lines_valid,
       IF(ROW_COUNT() = 0, 'REJECTED: not enough stock for at least one product', 'INSERTED') AS result;
ROLLBACK;
DROP TEMPORARY TABLE IF EXISTS tmp_cart;


-- BLOCK 3F: AFTER ALL REJECTION TESTS (screenshot) - nothing changed
SELECT (SELECT COUNT(*) FROM Orders)     AS orders_after_rejects,
       (SELECT COUNT(*) FROM OrderItems) AS items_after_rejects,
       (SELECT SUM(StockQty) FROM Products) AS total_stock_after_rejects,
       (SELECT COUNT(*) FROM Customers WHERE CustomerID = 9999) AS temp_customer_left;


-- ============================================================================
-- PART 4: REGISTER PAYMENT (VALID -> COMMIT)
-- Covers: Amount verification against order total, recording Paid payment,
--         updating OrderStatus from Pending to Confirmed atomically.
-- ============================================================================

-- BLOCK 4.1: BEFORE PAYMENT (screenshot)
SELECT o.OrderID, o.OrderStatus,
       COALESCE(SUM(oi.Quantity * oi.UnitPrice), 0) AS order_total
FROM Orders o
LEFT JOIN OrderItems oi ON o.OrderID = oi.OrderID
WHERE o.OrderID = @order_ok
GROUP BY o.OrderID, o.OrderStatus;

SELECT * FROM Payments WHERE OrderID = @order_ok;


-- BLOCK 4.2: PAYMENT TRANSACTION (select all & Execute)
START TRANSACTION;

SET @pay_amount = 4400.00;   -- the amount sent by the customer (input): 2 x 2200 from Part 1

SET @ord_status = NULL, @expected_total = NULL;

-- Lock order row to prevent concurrent duplicate payments
SELECT OrderStatus INTO @ord_status
FROM Orders
WHERE OrderID = @order_ok
FOR UPDATE;

SELECT COALESCE(SUM(Quantity * UnitPrice), 0) INTO @expected_total
FROM OrderItems
WHERE OrderID = @order_ok;

INSERT INTO Payments (OrderID, PaymentDate, Amount, PaymentMethod, PaymentStatus)
SELECT @order_ok, NOW(), @pay_amount, 'Credit Card', 'Paid'
FROM DUAL
WHERE @ord_status = 'Pending'
  AND @expected_total > 0
  AND @pay_amount = @expected_total
  AND NOT EXISTS (
      SELECT 1 FROM Payments
      WHERE OrderID = @order_ok AND PaymentStatus = 'Paid'
  );

SET @pay_inserted = ROW_COUNT();

UPDATE Orders
SET OrderStatus = 'Confirmed'
WHERE OrderID = @order_ok
  AND OrderStatus = 'Pending'
  AND @pay_inserted = 1;

SET @order_confirmed = ROW_COUNT();

SELECT
    @order_ok        AS order_id,
    @pay_amount      AS paid_amount,
    @expected_total  AS order_total,
    @pay_inserted    AS pay_inserted,
    @order_confirmed AS order_confirmed;


-- BLOCK 4.3: COMMIT PAYMENT (run alone)
COMMIT;


-- BLOCK 4.4: AFTER PAYMENT COMMIT (screenshot)
SELECT OrderID, OrderStatus FROM Orders WHERE OrderID = @order_ok;
SELECT * FROM Payments WHERE OrderID = @order_ok;


-- ============================================================================
-- PART 5: FAILED PAYMENT RECORDED -> ORDER STAYS PENDING (BR33)
-- ============================================================================

-- BLOCK 5.1: BEFORE FAILED PAYMENT ON PENDING ORDER 41 (screenshot)
SELECT OrderID, OrderStatus FROM Orders WHERE OrderID = 41;
SELECT * FROM Payments WHERE OrderID = 41;


-- BLOCK 5.2: RECORD FAILED PAYMENT & COMMIT (select all & Execute)
START TRANSACTION;

SET @p41_amount = 540.00;   -- the amount sent by the customer (input)
SET @p41_status = NULL, @p41_total = NULL;

SELECT OrderStatus INTO @p41_status
FROM Orders
WHERE OrderID = 41
FOR UPDATE;

SELECT COALESCE(SUM(Quantity * UnitPrice), 0) INTO @p41_total
FROM OrderItems
WHERE OrderID = 41;

INSERT INTO Payments (OrderID, PaymentDate, Amount, PaymentMethod, PaymentStatus)
SELECT 41, NOW(), @p41_amount, 'Wallet', 'Failed'
FROM DUAL
WHERE @p41_status = 'Pending'
  AND @p41_total > 0
  AND @p41_amount = @p41_total;

SELECT ROW_COUNT() AS failed_payment_recorded;
COMMIT;


-- BLOCK 5.3: AFTER FAILED PAYMENT (screenshot - Order 41 remains Pending)
SELECT OrderID, OrderStatus FROM Orders WHERE OrderID = 41;
SELECT * FROM Payments WHERE OrderID = 41;


-- ============================================================================
-- PART 6: REJECT PAYMENT VIOLATIONS (DUPLICATE PAID, WRONG AMOUNT, NON-PENDING ORDER, MISSING ORDER,
--         INVALID METHOD, AND THE TWO TRIGGER RULES)
-- ============================================================================

-- BLOCK 6.0: BEFORE ALL PAYMENT REJECTION TESTS (screenshot)
SELECT (SELECT COUNT(*) FROM Payments) AS payments_before_rejects,
       (SELECT COUNT(*) FROM Payments WHERE PaymentStatus = 'Paid') AS paid_before_rejects,
       (SELECT COUNT(*) FROM Orders WHERE OrderStatus = 'Confirmed') AS confirmed_before_rejects;


-- BLOCK 6A.1: REJECT DUPLICATE PAID PAYMENT ON AN ALREADY PAID ORDER (screenshot)
-- The status condition is NOT used here: the only reason for the rejection is the existing Paid payment.
START TRANSACTION;

SELECT COALESCE(SUM(Quantity * UnitPrice), 0) INTO @dup_total
FROM OrderItems
WHERE OrderID = @order_ok;

INSERT INTO Payments (OrderID, PaymentDate, Amount, PaymentMethod, PaymentStatus)
SELECT o.OrderID, NOW(), @dup_total, 'Cash', 'Paid'
FROM Orders o
WHERE o.OrderID = @order_ok
  AND NOT EXISTS (
      SELECT 1 FROM Payments p
      WHERE p.OrderID = o.OrderID AND p.PaymentStatus = 'Paid'
  );

SELECT ROW_COUNT() AS duplicate_paid_inserted,
       IF(ROW_COUNT() = 0, 'REJECTED: order already has a successful payment', 'INSERTED') AS result;
ROLLBACK;


-- BLOCK 6A.2: VERIFY ONLY ONE PAID PAYMENT EXISTS (screenshot)
SELECT * FROM Payments WHERE OrderID = @order_ok;


-- BLOCK 6B.1: REJECT WRONG PAYMENT AMOUNT ON PENDING ORDER 41 (screenshot)
START TRANSACTION;

SELECT COALESCE(SUM(Quantity * UnitPrice), 0) INTO @real_total_41
FROM OrderItems
WHERE OrderID = 41;

SET @wrong_amount = 100.00;   -- the amount sent by the customer (input), the real total is 540

INSERT INTO Payments (OrderID, PaymentDate, Amount, PaymentMethod, PaymentStatus)
SELECT o.OrderID, NOW(), @wrong_amount, 'Cash', 'Paid'
FROM Orders o
WHERE o.OrderID = 41
  AND o.OrderStatus = 'Pending'
  AND @wrong_amount = @real_total_41
  AND NOT EXISTS (
      SELECT 1 FROM Payments p
      WHERE p.OrderID = o.OrderID AND p.PaymentStatus = 'Paid'
  );

SELECT ROW_COUNT() AS wrong_amount_paid_inserted,
       @wrong_amount AS sent_amount, @real_total_41 AS real_total,
       IF(ROW_COUNT() = 0, 'REJECTED: amount does not match the order total', 'INSERTED') AS result;
ROLLBACK;


-- BLOCK 6C: REJECT PAYING A CANCELLED ORDER (order 25) (screenshot)
START TRANSACTION;

INSERT INTO Payments (OrderID, PaymentDate, Amount, PaymentMethod, PaymentStatus)
SELECT o.OrderID, NOW(), 100.00, 'Cash', 'Paid'
FROM Orders o
WHERE o.OrderID = 25
  AND o.OrderStatus = 'Pending';

SELECT ROW_COUNT() AS cancelled_order_paid_inserted,
       IF(ROW_COUNT() = 0, 'REJECTED: only a Pending order can be paid', 'INSERTED') AS result;
ROLLBACK;


-- BLOCK 6D: REJECT PAYMENT FOR AN ORDER THAT DOES NOT EXIST (screenshot)
START TRANSACTION;

INSERT INTO Payments (OrderID, PaymentDate, Amount, PaymentMethod, PaymentStatus)
SELECT o.OrderID, NOW(), 100.00, 'Cash', 'Paid'
FROM Orders o
WHERE o.OrderID = 99999
  AND o.OrderStatus = 'Pending';

SELECT ROW_COUNT() AS missing_order_paid_inserted,
       IF(ROW_COUNT() = 0, 'REJECTED: order does not exist', 'INSERTED') AS result;
ROLLBACK;


-- BLOCK 6F: INVALID PAYMENT METHOD IS REJECTED BY THE DATABASE (screenshot the error)
-- EXPECTED ERROR 3819: Check constraint 'chk_payments_method' is violated.
START TRANSACTION;

INSERT INTO Payments (OrderID, PaymentDate, Amount, PaymentMethod, PaymentStatus)
VALUES (41, NOW(), 540.00, 'Bitcoin', 'Paid');

ROLLBACK;


-- BLOCK 6G: SECOND PAID PAYMENT ON A PAID ORDER IS REJECTED BY THE TRIGGER (screenshot the error)
-- Even a direct INSERT (without the guard used in the transaction) cannot create a second Paid payment.
-- EXPECTED ERROR 1644: This order already has a successful payment
START TRANSACTION;

INSERT INTO Payments (OrderID, PaymentDate, Amount, PaymentMethod, PaymentStatus)
VALUES (@order_ok, NOW(),
        (SELECT SUM(Quantity * UnitPrice) FROM OrderItems WHERE OrderID = @order_ok),
        'Cash', 'Paid');

ROLLBACK;


-- BLOCK 6H: PAID PAYMENT WITH A WRONG AMOUNT IS REJECTED BY THE TRIGGER (screenshot the error)
-- Order 41 has no Paid payment yet, its total is 540.
-- EXPECTED ERROR 1644: A Paid payment must equal the order total
START TRANSACTION;

INSERT INTO Payments (OrderID, PaymentDate, Amount, PaymentMethod, PaymentStatus)
VALUES (41, NOW(), 100.00, 'Cash', 'Paid');

ROLLBACK;


-- BLOCK 6E: AFTER ALL PAYMENT REJECTION TESTS (screenshot) - nothing changed
SELECT (SELECT COUNT(*) FROM Payments) AS payments_after_rejects,
       (SELECT COUNT(*) FROM Payments WHERE PaymentStatus = 'Paid') AS paid_after_rejects,
       (SELECT COUNT(*) FROM Orders WHERE OrderStatus = 'Confirmed') AS confirmed_after_rejects;
SELECT OrderID, OrderStatus FROM Orders WHERE OrderID IN (41, 25);


-- ============================================================================
-- PART 7: FINAL CONSISTENCY CHECK AFTER THE OPERATIONS (first 4 rows must be 0, last 2 rows must be 2 and 1)
-- ============================================================================
SELECT 'Paid amount <> order total' AS CheckName, COUNT(*) AS Violations
FROM Payments p
JOIN (SELECT OrderID, SUM(Quantity * UnitPrice) AS Total FROM OrderItems GROUP BY OrderID) t ON t.OrderID = p.OrderID
WHERE p.PaymentStatus = 'Paid' AND p.Amount <> t.Total
UNION ALL
SELECT 'Orders with more than one Paid payment', COUNT(*)
FROM (SELECT OrderID FROM Payments WHERE PaymentStatus = 'Paid' GROUP BY OrderID HAVING COUNT(*) > 1) x
UNION ALL
SELECT 'Orders without items', COUNT(*)
FROM Orders o WHERE NOT EXISTS (SELECT 1 FROM OrderItems i WHERE i.OrderID = o.OrderID)
UNION ALL
SELECT 'Products with negative stock', COUNT(*) FROM Products WHERE StockQty < 0
UNION ALL
SELECT 'Customers 11 and 12 still without orders (expect 2)', COUNT(*)
FROM Customers c WHERE c.CustomerID IN (11, 12) AND NOT EXISTS (SELECT 1 FROM Orders o WHERE o.CustomerID = c.CustomerID)
UNION ALL
SELECT 'Order of Part 1B has 3 lines (expect 1)', COUNT(*)
FROM (SELECT OrderID FROM OrderItems WHERE OrderID = @m_order_id GROUP BY OrderID HAVING COUNT(*) = 3) y;
