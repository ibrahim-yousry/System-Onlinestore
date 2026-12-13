
USE OnlineStoreDB;

-- ============================================================================
-- PART 1: CREATE ORDER (VALID -> COMMIT)
-- ============================================================================

-- BLOCK 1.1: BEFORE (screenshot)
SELECT ProductID, ProductName, UnitPrice, StockQty, IsActive
FROM Products
WHERE ProductID = 4;

SELECT CustomerID, Address, City
FROM CustomerProfiles
WHERE CustomerID = 11;

SELECT COUNT(*) AS orders_before FROM Orders;
SELECT COUNT(*) AS items_before  FROM OrderItems;

-- BLOCK 1.2: TRANSACTION (select all of Block 1.2 & Execute)
START TRANSACTION;

SET @cust_id = 11;
SET @emp_id  = 4;
SET @prod_id = 4;
SET @qty     = 2;
SET @curr_price = NULL, @curr_stock = NULL, @is_active = NULL, @ship_addr = NULL, @ship_city = NULL;
SELECT UnitPrice, StockQty, IsActive
INTO @curr_price, @curr_stock, @is_active
FROM Products
WHERE ProductID = @prod_id
FOR UPDATE;

SELECT Address, City
INTO @ship_addr, @ship_city
FROM CustomerProfiles
WHERE CustomerID = @cust_id;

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

INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
SELECT @order_id, @prod_id, @qty, @curr_price
FROM DUAL
WHERE @order_id IS NOT NULL;

SET @item_inserted = ROW_COUNT();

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
-- PART 2: PROBLEM MIDWAY IN CREATE ORDER -> FULL ROLLBACK
-- ============================================================================

-- BLOCK 2.1: BEFORE (screenshot)
SELECT ProductID, ProductName, UnitPrice, StockQty, IsActive
FROM Products
WHERE ProductID = 14;

SELECT COUNT(*) AS orders_before_rb FROM Orders;
SELECT COUNT(*) AS items_before_rb  FROM OrderItems;

-- BLOCK 2.2: TRANSACTION WITH INSUFFICIENT STOCK (select all & Execute)
START TRANSACTION;

SET @rb_cust_id = 11;
SET @rb_emp_id  = 4;
SET @rb_prod_id = 14;
SET @rb_qty     = 10;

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
    @rb_stock_updated AS rb_stock_updated;

-- BLOCK 2.3: FULL ROLLBACK (run alone when rb_stock_updated = 0; screenshot tentative rows first)
SELECT * FROM Orders WHERE OrderID = @rb_order_id;
SELECT * FROM OrderItems WHERE OrderID = @rb_order_id;
ROLLBACK;

-- BLOCK 2.4: AFTER FULL ROLLBACK (screenshot)
SELECT * FROM Orders     WHERE OrderID = @rb_order_id;
SELECT * FROM OrderItems WHERE OrderID = @rb_order_id;
SELECT ProductID, ProductName, StockQty FROM Products WHERE ProductID = 14;
SELECT COUNT(*) AS orders_after_rb FROM Orders;
SELECT COUNT(*) AS items_after_rb  FROM OrderItems;


-- ============================================================================
-- PART 3: REGISTER PAYMENT (VALID -> COMMIT)
-- ============================================================================

-- BLOCK 3.1: BEFORE PAYMENT (screenshot)
SELECT o.OrderID, o.OrderStatus,
       COALESCE(SUM(oi.Quantity * oi.UnitPrice), 0) AS order_total
FROM Orders o
LEFT JOIN OrderItems oi ON o.OrderID = oi.OrderID
WHERE o.OrderID = @order_ok
GROUP BY o.OrderID, o.OrderStatus;

SELECT * FROM Payments WHERE OrderID = @order_ok;

-- BLOCK 3.2: PAYMENT TRANSACTION (select all & Execute)
START TRANSACTION;

SELECT OrderStatus INTO @ord_status
FROM Orders
WHERE OrderID = @order_ok
FOR UPDATE;

SELECT COALESCE(SUM(Quantity * UnitPrice), 0) INTO @expected_total
FROM OrderItems
WHERE OrderID = @order_ok;

SET @pay_amount = @expected_total;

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
    @pay_inserted    AS pay_inserted,
    @order_confirmed AS order_confirmed;

-- BLOCK 3.3: COMMIT PAYMENT (run alone ONLY if both counts are 1; otherwise ROLLBACK)
COMMIT;

-- BLOCK 3.4: AFTER PAYMENT COMMIT (screenshot)
SELECT OrderID, OrderStatus FROM Orders WHERE OrderID = @order_ok;
SELECT * FROM Payments WHERE OrderID = @order_ok;


-- ============================================================================
-- PART 4: CANCEL A PAID ORDER (VALID -> COMMIT)
-- ============================================================================

-- BLOCK 4.1: BEFORE (screenshot)
SELECT OrderID, CustomerID, OrderStatus FROM Orders WHERE OrderID = 39;
SELECT OrderID, ProductID, Quantity FROM OrderItems WHERE OrderID = 39;
SELECT PaymentID, OrderID, Amount, PaymentStatus FROM Payments WHERE OrderID = 39;
SELECT COUNT(*) AS shipments_of_order FROM Shipments WHERE OrderID = 39;
SELECT ProductID, ProductName, StockQty FROM Products WHERE ProductID IN (1, 12);

-- BLOCK 4.2: CANCEL TRANSACTION (select all of Block 4.2 & Execute)
START TRANSACTION;

SET @cx_order = 39;

SET @cx_status = NULL;

SELECT OrderStatus INTO @cx_status
FROM Orders
WHERE OrderID = @cx_order
FOR UPDATE;

SELECT p.ProductID, p.StockQty
FROM Products p
JOIN OrderItems oi ON oi.ProductID = p.ProductID
WHERE oi.OrderID = @cx_order
ORDER BY p.ProductID
FOR UPDATE OF p;

SELECT COUNT(*) INTO @cx_shipments FROM Shipments WHERE OrderID = @cx_order;
SELECT COUNT(*) INTO @cx_paid      FROM Payments  WHERE OrderID = @cx_order AND PaymentStatus = 'Paid';
SELECT COUNT(*) INTO @cx_lines FROM OrderItems WHERE OrderID = @cx_order;

UPDATE Orders
SET OrderStatus = 'Cancelled'
WHERE OrderID = @cx_order
  AND OrderStatus IN ('Pending', 'Confirmed', 'Processing')
  AND @cx_shipments = 0;

SET @cx_cancelled = ROW_COUNT();

UPDATE Payments
SET PaymentStatus = 'Refunded'
WHERE OrderID = @cx_order
  AND PaymentStatus = 'Paid'
  AND @cx_cancelled = 1;

SET @cx_refunded = ROW_COUNT();

UPDATE Products p
JOIN OrderItems oi ON oi.ProductID = p.ProductID
SET p.StockQty = p.StockQty + oi.Quantity
WHERE oi.OrderID = @cx_order
  AND @cx_cancelled = 1;

SET @cx_restocked = ROW_COUNT();

SELECT
    @cx_order     AS order_id,
    @cx_status    AS status_before,
    @cx_paid      AS paid_payments,
    @cx_cancelled AS order_cancelled,
    @cx_refunded  AS payment_refunded,
    @cx_restocked AS products_restocked,
    @cx_lines AS expected_products,
    IF(@cx_cancelled = 1 AND @cx_refunded = @cx_paid AND @cx_restocked = @cx_lines, 'OK -> COMMIT (Block 4.3)', 'REJECTED -> ROLLBACK') AS decision;

-- BLOCK 4.3: COMMIT (run alone ONLY if counts are 1, 1, 2; otherwise ROLLBACK)
COMMIT;

-- BLOCK 4.4: AFTER COMMIT (screenshot) - status Cancelled, payment Refunded, stock 30 -> 32 and 63 -> 66
SELECT OrderID, CustomerID, OrderStatus FROM Orders WHERE OrderID = 39;
SELECT OrderID, ProductID, Quantity FROM OrderItems WHERE OrderID = 39;
SELECT PaymentID, OrderID, Amount, PaymentStatus FROM Payments WHERE OrderID = 39;
SELECT ProductID, ProductName, StockQty FROM Products WHERE ProductID IN (1, 12);


-- ============================================================================
-- PART 5: SHIP AN ORDER (VALID -> COMMIT)
-- ============================================================================

-- BLOCK 5.1: BEFORE (screenshot)
SELECT OrderID, CustomerID, OrderStatus, ShippingAddress, ShippingCity FROM Orders WHERE OrderID = 33;
SELECT PaymentID, OrderID, Amount, PaymentStatus FROM Payments WHERE OrderID = 33;
SELECT * FROM Shipments WHERE OrderID = 33;
SELECT COUNT(*) AS shipments_before FROM Shipments;

-- BLOCK 5.2: SHIP TRANSACTION (select all of Block 5.2 & Execute)
START TRANSACTION;

SET @sh_order    = 33;
SET @sh_tracking = 'TRK101369';
SET @sh_carrier  = 'Aramex';

SET @sh_status = NULL;

SELECT OrderStatus INTO @sh_status
FROM Orders
WHERE OrderID = @sh_order
FOR UPDATE;

SELECT COUNT(*) INTO @sh_paid FROM Payments  WHERE OrderID = @sh_order AND PaymentStatus = 'Paid';
SELECT COUNT(*) INTO @sh_ship FROM Shipments WHERE OrderID = @sh_order;

INSERT INTO Shipments (OrderID, TrackingNumber, Carrier, ShipmentDate, DeliveredAt, ShipmentStatus)
SELECT @sh_order, @sh_tracking, @sh_carrier, NOW(), NULL, 'Shipped'
FROM DUAL
WHERE @sh_status IN ('Confirmed', 'Processing')
  AND @sh_paid = 1
  AND @sh_ship = 0;

SET @sh_inserted = ROW_COUNT();

UPDATE Orders
SET OrderStatus = 'Shipped'
WHERE OrderID = @sh_order
  AND OrderStatus IN ('Confirmed', 'Processing')
  AND @sh_inserted = 1;

SET @sh_updated = ROW_COUNT();

SELECT
    @sh_order    AS order_id,
    @sh_status   AS status_before,
    @sh_paid     AS paid_payments,
    @sh_ship     AS existing_shipments,
    @sh_inserted AS shipment_inserted,
    @sh_updated  AS order_updated,
    IF(@sh_inserted = 1 AND @sh_updated = 1, 'OK -> COMMIT (Block 5.3)', 'REJECTED -> ROLLBACK') AS decision;

-- BLOCK 5.3: COMMIT (run alone ONLY if both counts are 1; otherwise ROLLBACK)
COMMIT;

-- BLOCK 5.4: AFTER COMMIT (screenshot)
SELECT OrderID, CustomerID, OrderStatus FROM Orders WHERE OrderID = 33;
SELECT * FROM Shipments WHERE OrderID = 33;
SELECT COUNT(*) AS shipments_after FROM Shipments;


-- ============================================================================
-- PART 6: PARTIAL ROLLBACK WITH SAVEPOINT
-- ============================================================================

-- BLOCK 6.1: BEFORE (screenshot)
SELECT ProductID, ProductName, UnitPrice, StockQty, IsActive
FROM Products
WHERE ProductID IN (11, 13, 15);

SELECT CustomerID, Address, City FROM CustomerProfiles WHERE CustomerID = 6;

SELECT COUNT(*) AS orders_before_partial FROM Orders;
SELECT COUNT(*) AS items_before_partial  FROM OrderItems;

-- BLOCK 6.2: TRANSACTION WITH AN UNAVAILABLE EXTRA PRODUCT (select all of Block 6.2 & Execute)
START TRANSACTION;

SET @pr_cust_id = 6;
SET @pr_emp_id  = 5;
SET @pr_addr = NULL, @pr_city = NULL;

SELECT ProductID, StockQty
FROM Products
WHERE ProductID IN (11, 13, 15)
ORDER BY ProductID
FOR UPDATE;

SELECT Address, City INTO @pr_addr, @pr_city
FROM CustomerProfiles
WHERE CustomerID = @pr_cust_id;

INSERT INTO Orders (CustomerID, EmployeeID, OrderDate, OrderStatus, ShippingAddress, ShippingCity)
SELECT @pr_cust_id, @pr_emp_id, NOW(), 'Pending', @pr_addr, @pr_city
FROM DUAL
WHERE @pr_addr IS NOT NULL AND CHAR_LENGTH(TRIM(@pr_addr)) > 0
  AND @pr_city IS NOT NULL AND CHAR_LENGTH(TRIM(@pr_city)) > 0;

SET @pr_order_id = IF(ROW_COUNT() > 0, LAST_INSERT_ID(), NULL);

INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
SELECT @pr_order_id, ProductID, 2, UnitPrice FROM Products WHERE ProductID = 13 AND @pr_order_id IS NOT NULL;

UPDATE Products SET StockQty = StockQty - 2
WHERE ProductID = 13 AND IsActive = 1 AND StockQty >= 2 AND @pr_order_id IS NOT NULL;
SET @pr_line1 = ROW_COUNT();

INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
SELECT @pr_order_id, ProductID, 1, UnitPrice FROM Products WHERE ProductID = 11 AND @pr_order_id IS NOT NULL;

UPDATE Products SET StockQty = StockQty - 1
WHERE ProductID = 11 AND IsActive = 1 AND StockQty >= 1 AND @pr_order_id IS NOT NULL;
SET @pr_line2 = ROW_COUNT();

SAVEPOINT sp_extra_item;

INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
SELECT @pr_order_id, ProductID, 1, UnitPrice FROM Products WHERE ProductID = 15 AND @pr_order_id IS NOT NULL;

UPDATE Products SET StockQty = StockQty - 1
WHERE ProductID = 15 AND IsActive = 1 AND StockQty >= 1 AND @pr_order_id IS NOT NULL;
SET @pr_extra = ROW_COUNT();

SELECT
    @pr_order_id AS pr_order_id,
    @pr_line1    AS line1_stock_updated,
    @pr_line2    AS line2_stock_updated,
    @pr_extra    AS extra_stock_updated,
    IF(@pr_extra = 0,
       'PROBLEM: extra product not available -> run ROLLBACK TO SAVEPOINT (Block 6.3)',
       'OK -> COMMIT') AS decision;

SELECT OrderID, ProductID, Quantity, UnitPrice FROM OrderItems WHERE OrderID = @pr_order_id;
SELECT ProductID, StockQty FROM Products WHERE ProductID IN (11, 13, 15);

-- BLOCK 6.3: PARTIAL ROLLBACK (run alone when extra_stock_updated = 0)
ROLLBACK TO SAVEPOINT sp_extra_item;

-- BLOCK 6.4: STATE AFTER THE PARTIAL ROLLBACK, STILL INSIDE THE TRANSACTION (screenshot)
SELECT * FROM Orders WHERE OrderID = @pr_order_id;
SELECT OrderID, ProductID, Quantity, UnitPrice FROM OrderItems WHERE OrderID = @pr_order_id;
SELECT ProductID, StockQty FROM Products WHERE ProductID IN (11, 13, 15);

SELECT @pr_line1 AS line1_stock_updated, @pr_line2 AS line2_stock_updated,
       (SELECT COUNT(*) FROM OrderItems WHERE OrderID = @pr_order_id) AS kept_lines,
       (SELECT COUNT(*) FROM OrderItems WHERE OrderID = @pr_order_id AND ProductID = 15) AS extra_lines;

-- BLOCK 6.5: COMMIT (run alone ONLY if results above are 1, 1, 2, 0; otherwise ROLLBACK)
COMMIT;

-- BLOCK 6.6: AFTER COMMIT (screenshot)
SELECT * FROM Orders WHERE OrderID = @pr_order_id;
SELECT OrderID, ProductID, Quantity, UnitPrice FROM OrderItems WHERE OrderID = @pr_order_id;
SELECT ProductID, ProductName, StockQty FROM Products WHERE ProductID IN (11, 13, 15);
SELECT COUNT(*) AS orders_after_partial FROM Orders;
SELECT COUNT(*) AS items_after_partial  FROM OrderItems;


-- ============================================================================
-- PART 7: RESTOCK PRODUCT -> COMMIT
-- ============================================================================

-- BLOCK 7.1: BEFORE RESTOCK (screenshot)
SELECT ProductID, ProductName, StockQty FROM Products WHERE ProductID = 14;

-- BLOCK 7.2: RESTOCK TRANSACTION (select all & Execute)
START TRANSACTION;
SET @restock_id = 14;
SET @received_qty = 20;
SELECT StockQty INTO @stock_before_receipt
FROM Products WHERE ProductID = @restock_id FOR UPDATE;

UPDATE Products
SET StockQty = StockQty + @received_qty
WHERE ProductID = @restock_id AND @received_qty > 0;
SET @restock_updated = ROW_COUNT();
SELECT @restock_updated AS restocked_products,
       @stock_before_receipt AS stock_before,
       @received_qty AS received_quantity;

-- BLOCK 7.3: COMMIT (run alone ONLY if restocked_products = 1; otherwise ROLLBACK)
COMMIT;

-- BLOCK 7.4: AFTER RESTOCK (screenshot)
SELECT ProductID, ProductName, StockQty FROM Products WHERE ProductID = @restock_id;


-- ============================================================================
-- PART 8: INCREASE PRICES BASED ON PAID SALES -> COMMIT
-- ============================================================================

-- BLOCK 8.1: BEFORE PRICE UPDATE (screenshot)
SELECT p.ProductID, p.ProductName, p.UnitPrice,
       sold.PaidUnits, ROUND(p.UnitPrice * 1.05, 2) AS expected_new_price
FROM Products p
JOIN (
    SELECT oi.ProductID, SUM(oi.Quantity) AS PaidUnits
    FROM OrderItems oi
    WHERE EXISTS (
        SELECT 1 FROM Payments pay
        WHERE pay.OrderID = oi.OrderID AND pay.PaymentStatus = 'Paid'
    )
    GROUP BY oi.ProductID
    HAVING SUM(oi.Quantity) >= 10
) sold ON sold.ProductID = p.ProductID
ORDER BY p.ProductID;
SELECT OrderID, ProductID, UnitPrice
FROM OrderItems WHERE OrderID = @order_ok;

-- BLOCK 8.2: UPDATE BASED ON ANOTHER QUERY (select all & Execute)
START TRANSACTION;
UPDATE Products p
JOIN (
    SELECT oi.ProductID, SUM(oi.Quantity) AS PaidUnits
    FROM OrderItems oi
    WHERE EXISTS (
        SELECT 1 FROM Payments pay
        WHERE pay.OrderID = oi.OrderID AND pay.PaymentStatus = 'Paid'
    )
    GROUP BY oi.ProductID
    HAVING SUM(oi.Quantity) >= 10
) sold ON sold.ProductID = p.ProductID
SET p.UnitPrice = ROUND(p.UnitPrice * 1.05, 2);
SET @prices_updated = ROW_COUNT();
SELECT @prices_updated AS products_repriced;

-- BLOCK 8.3: COMMIT (run alone after verifying product count; otherwise ROLLBACK)
COMMIT;

-- BLOCK 8.4: AFTER PRICE UPDATE (screenshot)
SELECT p.ProductID, p.ProductName, p.UnitPrice AS new_price, sold.PaidUnits
FROM Products p
JOIN (
    SELECT oi.ProductID, SUM(oi.Quantity) AS PaidUnits
    FROM OrderItems oi
    WHERE EXISTS (
        SELECT 1 FROM Payments pay
        WHERE pay.OrderID = oi.OrderID AND pay.PaymentStatus = 'Paid'
    )
    GROUP BY oi.ProductID
    HAVING SUM(oi.Quantity) >= 10
) sold ON sold.ProductID = p.ProductID
ORDER BY p.ProductID;
SELECT OrderID, ProductID, UnitPrice
FROM OrderItems WHERE OrderID = @order_ok;

