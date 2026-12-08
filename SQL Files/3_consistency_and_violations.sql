-- ============================================================
-- Task 3: data consistency checks + rejected rule violations
-- Run AFTER online_store_Schema.sql and insert_value.sql
-- (use the version of insert_value.sql that includes
--  ShippingAddress / ShippingCity in the Orders insert).
-- ============================================================
USE OnlineStoreDB;
ROLLBACK;  -- close any transaction left open by a previous run

-- ============================================================
-- PART 1 - CONSISTENCY CHECKS (read-only)
-- ============================================================

-- 1.1 Summary: every check below must return Violations = 0
SELECT 'C01 Paid payment amount <> order total' AS CheckName, COUNT(*) AS Violations
FROM Payments p
JOIN (SELECT OrderID, SUM(Quantity * UnitPrice) AS Total FROM OrderItems GROUP BY OrderID) t
  ON t.OrderID = p.OrderID
WHERE p.PaymentStatus = 'Paid' AND p.Amount <> t.Total
UNION ALL
SELECT 'C02 Orders with more than one Paid payment', COUNT(*)
FROM (SELECT OrderID FROM Payments WHERE PaymentStatus = 'Paid'
      GROUP BY OrderID HAVING COUNT(*) > 1) x
UNION ALL
SELECT 'C03 Orders without items', COUNT(*)
FROM Orders o
WHERE NOT EXISTS (SELECT 1 FROM OrderItems i WHERE i.OrderID = o.OrderID)
UNION ALL
SELECT 'C04 Shipped/Delivered orders without a shipment', COUNT(*)
FROM Orders o
WHERE o.OrderStatus IN ('Shipped', 'Delivered')
  AND NOT EXISTS (SELECT 1 FROM Shipments s WHERE s.OrderID = o.OrderID)
UNION ALL
SELECT 'C05 Shipments whose order is not Shipped/Delivered', COUNT(*)
FROM Shipments s JOIN Orders o ON o.OrderID = s.OrderID
WHERE o.OrderStatus NOT IN ('Shipped', 'Delivered')
UNION ALL
SELECT 'C06 Order Delivered but shipment not Delivered (or the reverse)', COUNT(*)
FROM Shipments s JOIN Orders o ON o.OrderID = s.OrderID
WHERE (o.OrderStatus = 'Delivered') <> (s.ShipmentStatus = 'Delivered')
UNION ALL
SELECT 'C07 Confirmed/Processing/Shipped/Delivered orders without a Paid payment', COUNT(*)
FROM Orders o
WHERE o.OrderStatus IN ('Confirmed', 'Processing', 'Shipped', 'Delivered')
  AND NOT EXISTS (SELECT 1 FROM Payments p WHERE p.OrderID = o.OrderID AND p.PaymentStatus = 'Paid')
UNION ALL
SELECT 'C08 Pending orders that already have a Paid payment', COUNT(*)
FROM Orders o
WHERE o.OrderStatus = 'Pending'
  AND EXISTS (SELECT 1 FROM Payments p WHERE p.OrderID = o.OrderID AND p.PaymentStatus = 'Paid')
UNION ALL
SELECT 'C09 Cancelled orders that still have a Paid payment (must be Refunded)', COUNT(*)
FROM Orders o
WHERE o.OrderStatus = 'Cancelled'
  AND EXISTS (SELECT 1 FROM Payments p WHERE p.OrderID = o.OrderID AND p.PaymentStatus = 'Paid')
UNION ALL
SELECT 'C09b Refunded payments whose order is not Cancelled', COUNT(*)
FROM Payments p JOIN Orders o ON o.OrderID = p.OrderID
WHERE p.PaymentStatus = 'Refunded' AND o.OrderStatus <> 'Cancelled'
UNION ALL
SELECT 'C10 Products with negative stock', COUNT(*)
FROM Products WHERE StockQty < 0
UNION ALL
SELECT 'C11 Reviews without a delivered purchase', COUNT(*)
FROM Reviews r
WHERE NOT EXISTS (
    SELECT 1 FROM Orders o JOIN OrderItems oi ON oi.OrderID = o.OrderID
    WHERE o.CustomerID = r.CustomerID AND oi.ProductID = r.ProductID
      AND o.OrderStatus = 'Delivered')
UNION ALL
SELECT 'C12 Shipments delivered before they were shipped', COUNT(*)
FROM Shipments WHERE DeliveredAt IS NOT NULL AND DeliveredAt < ShipmentDate
UNION ALL
SELECT 'C13 Shipments dated before their order', COUNT(*)
FROM Shipments s JOIN Orders o ON o.OrderID = s.OrderID
WHERE s.ShipmentDate < o.OrderDate
UNION ALL
SELECT 'C14 Payments dated before their order', COUNT(*)
FROM Payments p JOIN Orders o ON o.OrderID = p.OrderID
WHERE p.PaymentDate < o.OrderDate
UNION ALL
SELECT 'C15 Orders placed before the customer was created', COUNT(*)
FROM Orders o JOIN Customers c ON c.CustomerID = o.CustomerID
WHERE o.OrderDate < c.CreatedAt
UNION ALL
SELECT 'C16 Employees who are their own manager', COUNT(*)
FROM Employees WHERE ManagerID = EmployeeID;

-- 1.2 Detail query for any check that fails (example: C01)
SELECT p.PaymentID, p.OrderID, p.Amount, t.Total
FROM Payments p
JOIN (SELECT OrderID, SUM(Quantity * UnitPrice) AS Total FROM OrderItems GROUP BY OrderID) t
  ON t.OrderID = p.OrderID
WHERE p.PaymentStatus = 'Paid' AND p.Amount <> t.Total;

-- ------------------------------------------------------------
-- 1.3 Informational checks (results are expected, not "0")
-- ------------------------------------------------------------

-- Row counts (each main table must have at least 10 rows; Orders at least 40)
SELECT 'Customers' AS TableName, COUNT(*) AS Total FROM Customers
UNION ALL SELECT 'CustomerProfiles', COUNT(*) FROM CustomerProfiles
UNION ALL SELECT 'Employees', COUNT(*) FROM Employees
UNION ALL SELECT 'Categories', COUNT(*) FROM Categories
UNION ALL SELECT 'Products', COUNT(*) FROM Products
UNION ALL SELECT 'Orders', COUNT(*) FROM Orders
UNION ALL SELECT 'OrderItems', COUNT(*) FROM OrderItems
UNION ALL SELECT 'Payments', COUNT(*) FROM Payments
UNION ALL SELECT 'Shipments', COUNT(*) FROM Shipments
UNION ALL SELECT 'Reviews', COUNT(*) FROM Reviews;

-- Orders per month (several months)
SELECT DATE_FORMAT(OrderDate, '%Y-%m') AS OrderMonth, COUNT(*) AS Orders
FROM Orders GROUP BY OrderMonth ORDER BY OrderMonth;

-- Orders per status and payments per status
SELECT 'Order' AS Kind, OrderStatus AS Status, COUNT(*) AS Total FROM Orders GROUP BY OrderStatus
UNION ALL
SELECT 'Payment', PaymentStatus, COUNT(*) FROM Payments GROUP BY PaymentStatus
UNION ALL
SELECT 'Shipment', ShipmentStatus, COUNT(*) FROM Shipments GROUP BY ShipmentStatus;

-- Customers with no orders (expected: 11 and 12)
SELECT c.CustomerID, c.FirstName, c.LastName
FROM Customers c LEFT JOIN Orders o ON o.CustomerID = c.CustomerID
WHERE o.OrderID IS NULL;

-- Products never sold (expected: 14, 15, 16)
SELECT p.ProductID, p.ProductName, p.IsActive
FROM Products p LEFT JOIN OrderItems oi ON oi.ProductID = p.ProductID
WHERE oi.ProductID IS NULL;

-- Optional (NULL) values present in the data
SELECT 'Customers.Phone IS NULL' AS Optional, COUNT(*) AS Total FROM Customers WHERE Phone IS NULL
UNION ALL SELECT 'Orders.EmployeeID IS NULL', COUNT(*) FROM Orders WHERE EmployeeID IS NULL
UNION ALL SELECT 'Categories.Description IS NULL', COUNT(*) FROM Categories WHERE Description IS NULL
UNION ALL SELECT 'CustomerProfiles.BirthDate IS NULL', COUNT(*) FROM CustomerProfiles WHERE BirthDate IS NULL
UNION ALL SELECT 'Shipments.DeliveredAt IS NULL', COUNT(*) FROM Shipments WHERE DeliveredAt IS NULL
UNION ALL SELECT 'Reviews.Comment IS NULL', COUNT(*) FROM Reviews WHERE Comment IS NULL;

-- Stock review: current stock next to the quantity reserved by non-cancelled orders
SELECT p.ProductID, p.ProductName, p.StockQty,
       COALESCE(SUM(CASE WHEN o.OrderStatus <> 'Cancelled' THEN oi.Quantity END), 0) AS ReservedByActiveOrders
FROM Products p
LEFT JOIN OrderItems oi ON oi.ProductID = p.ProductID
LEFT JOIN Orders o ON o.OrderID = oi.OrderID
GROUP BY p.ProductID, p.ProductName, p.StockQty
ORDER BY p.ProductID;

-- ============================================================
-- PART 2 - RULE VIOLATIONS (each must be rejected)
-- Take a screenshot of each error message.
-- IMPORTANT: enable "Continue on SQL Script Errors" in Workbench
-- (Query menu), or run:  mysql --force < 3_consistency_and_violations.sql
-- ============================================================
START TRANSACTION;

-- V01 [multi-table] EXPECTED ERROR 1644: Paid payment different from the order total
--     (order 41 total = 540)
INSERT INTO Payments (OrderID, Amount, PaymentMethod, PaymentStatus)
VALUES (41, 100.00, 'Cash', 'Paid');

-- V02 [multi-table] EXPECTED ERROR 1644: second Paid payment for an order that is already paid
INSERT INTO Payments (OrderID, Amount, PaymentMethod, PaymentStatus)
VALUES (1, 3700.00, 'Cash', 'Paid');

-- V03 [multi-table] EXPECTED ERROR 1644: review by a customer who never bought the product
INSERT INTO Reviews (CustomerID, ProductID, Rating, Comment)
VALUES (11, 1, 5, 'Never bought it');

-- V04 [multi-table] EXPECTED ERROR 1451: delete a customer who has orders (ON DELETE RESTRICT)
DELETE FROM Customers WHERE CustomerID = 1;

-- V05 [multi-table] EXPECTED ERROR 1451: delete a product that was sold (ON DELETE RESTRICT)
DELETE FROM Products WHERE ProductID = 1;

-- V06 [multi-table] EXPECTED ERROR 1451: delete an order that has payments and a shipment
DELETE FROM Orders WHERE OrderID = 1;

-- V07 [multi-table] EXPECTED ERROR 1452: order line for a product that does not exist (FK)
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
VALUES (41, 999999, 1, 10.00);

-- V08 [multi-table] EXPECTED ERROR 1452: order for a customer that does not exist (FK)
INSERT INTO Orders (CustomerID, OrderStatus, ShippingAddress, ShippingCity)
VALUES (999999, 'Pending', 'Nowhere', 'Nowhere');

-- V09 EXPECTED ERROR 3819: order line with quantity 0 (CHECK)
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice)
VALUES (41, 2, 0, 450.00);

-- V10 EXPECTED ERROR 3819: stock cannot become negative (CHECK); product 14 has stock 3
UPDATE Products SET StockQty = StockQty - 10 WHERE ProductID = 14;

-- V11 EXPECTED ERROR 1644: invalid order transition Delivered -> Pending
UPDATE Orders SET OrderStatus = 'Pending' WHERE OrderID = 1;

-- V12 EXPECTED ERROR 1644: invalid payment transition Failed -> Paid (payment 46)
UPDATE Payments SET PaymentStatus = 'Paid' WHERE PaymentID = 46;

-- V13 EXPECTED ERROR 1062: a second shipment for the same order (UNIQUE OrderID)
INSERT INTO Shipments (OrderID, TrackingNumber, Carrier, ShipmentStatus)
VALUES (1, 'TRK-DUPLICATE', 'DHL', 'Pending');

-- V14 EXPECTED ERROR 3819: Delivered shipment without a delivery date (CHECK; order 33 has no shipment)
INSERT INTO Shipments (OrderID, TrackingNumber, Carrier, ShipmentDate, DeliveredAt, ShipmentStatus)
VALUES (33, 'TRK-V14', 'Bosta', '2026-10-09 10:00:00', NULL, 'Delivered');

-- V15 EXPECTED ERROR 1364: order without a shipping address (NOT NULL, no default)
INSERT INTO Orders (CustomerID, OrderStatus) VALUES (1, 'Pending');

-- V16 EXPECTED ERROR 1644: employee manager cycle (employee 4 reports to 2, who reports to 1)
UPDATE Employees SET ManagerID = 4 WHERE EmployeeID = 1;

ROLLBACK;

-- ============================================================
-- PART 3 - Final check: the data is unchanged after the tests
-- (counts must match the row counts shown in Part 1)
-- ============================================================
SELECT
  (SELECT COUNT(*) FROM Customers)  AS Customers,
  (SELECT COUNT(*) FROM Orders)     AS Orders,
  (SELECT COUNT(*) FROM OrderItems) AS OrderItems,
  (SELECT COUNT(*) FROM Payments)   AS Payments,
  (SELECT COUNT(*) FROM Shipments)  AS Shipments,
  (SELECT COUNT(*) FROM Reviews)    AS Reviews;
