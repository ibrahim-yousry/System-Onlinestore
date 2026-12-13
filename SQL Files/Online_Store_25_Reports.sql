

USE OnlineStoreDB;

-- ============================================================================
-- Q01. Which customers have placed the most orders, including customers with no orders?
-- Coverage: LEFT JOIN; grouping; overall ranking
-- ============================================================================
SELECT c.CustomerID, c.FirstName, c.LastName,
       COUNT(o.OrderID) AS TotalOrders
FROM Customers c
LEFT JOIN Orders o ON o.CustomerID = c.CustomerID
GROUP BY c.CustomerID, c.FirstName, c.LastName
ORDER BY TotalOrders DESC, c.CustomerID;

-- ============================================================================
-- Q02. Which customers have never placed any orders?
-- Coverage: LEFT JOIN; missing records
-- ============================================================================
SELECT c.CustomerID, c.FirstName, c.LastName
FROM Customers c
LEFT JOIN Orders o ON o.CustomerID = c.CustomerID
WHERE o.OrderID IS NULL
ORDER BY c.CustomerID;

-- ============================================================================
-- Q03. Which shipping cities have received the highest number of orders?
-- Coverage: Historical shipping snapshot; grouping
-- ============================================================================
SELECT o.ShippingCity, COUNT(*) AS TotalOrders
FROM Orders o
GROUP BY o.ShippingCity
ORDER BY TotalOrders DESC, o.ShippingCity;

-- ============================================================================
-- Q04. How much has each customer spent through payments currently marked Paid?
-- Coverage: LEFT JOIN; conditional aggregation
-- ============================================================================
SELECT c.CustomerID, c.FirstName, c.LastName,
       COALESCE(SUM(CASE WHEN p.PaymentStatus = 'Paid'
                         THEN p.Amount ELSE 0 END), 0) AS TotalSpent
FROM Customers c
LEFT JOIN Orders o ON o.CustomerID = c.CustomerID
LEFT JOIN Payments p ON p.OrderID = o.OrderID
GROUP BY c.CustomerID, c.FirstName, c.LastName
ORDER BY TotalSpent DESC, c.CustomerID;

-- ============================================================================
-- Q05. How are customers classified as Gold, Silver or Bronze based on Paid spending?
-- Coverage: CASE classification; derived table
-- ============================================================================
SELECT cs.CustomerID, cs.FirstName, cs.LastName, cs.TotalSpent,
       CASE WHEN cs.TotalSpent > 10000 THEN 'Gold'
            WHEN cs.TotalSpent >= 5000 THEN 'Silver'
            ELSE 'Bronze' END AS CustomerCategory
FROM (
    SELECT c.CustomerID, c.FirstName, c.LastName,
           COALESCE(SUM(CASE WHEN p.PaymentStatus = 'Paid'
                             THEN p.Amount ELSE 0 END), 0) AS TotalSpent
    FROM Customers c
    LEFT JOIN Orders o ON o.CustomerID = c.CustomerID
    LEFT JOIN Payments p ON p.OrderID = o.OrderID
    GROUP BY c.CustomerID, c.FirstName, c.LastName
) cs
ORDER BY cs.TotalSpent DESC, cs.CustomerID;

-- ============================================================================
-- Q06. Which products have sold the most units through currently Paid orders?
-- Coverage: INNER JOIN; EXISTS prevents payment-attempt duplication
-- ============================================================================
SELECT p.ProductID, p.ProductName, SUM(oi.Quantity) AS TotalSold
FROM Products p
INNER JOIN OrderItems oi ON oi.ProductID = p.ProductID
WHERE EXISTS (
    SELECT 1 FROM Payments pay
    WHERE pay.OrderID = oi.OrderID AND pay.PaymentStatus = 'Paid'
)
GROUP BY p.ProductID, p.ProductName
ORDER BY TotalSold DESC, p.ProductID;

-- ============================================================================
-- Q07. Which products have never been sold through a currently Paid order?
-- ============================================================================
SELECT p.ProductID, p.ProductName
FROM Products p
WHERE NOT EXISTS (
    SELECT 1
    FROM OrderItems oi
    INNER JOIN Payments pay ON pay.OrderID = oi.OrderID
    WHERE oi.ProductID = p.ProductID AND pay.PaymentStatus = 'Paid'
)
ORDER BY p.ProductID;

-- ============================================================================
-- Q08. Which products are priced above the current average price of their category?
-- ============================================================================
SELECT p.ProductID, p.ProductName, ca.CategoryName, p.UnitPrice
FROM Products p
INNER JOIN Categories ca ON ca.CategoryID = p.CategoryID
WHERE p.UnitPrice > (
    SELECT AVG(p2.UnitPrice)
    FROM Products p2
    WHERE p2.CategoryID = p.CategoryID
)
ORDER BY p.CategoryID, p.UnitPrice DESC, p.ProductID;

-- ============================================================================
-- Q09. Which categories generate the most product revenue from currently Paid orders?
-- ============================================================================
SELECT ca.CategoryID, ca.CategoryName,
       COALESCE(SUM(
           CASE WHEN EXISTS (
               SELECT 1 FROM Payments pay
               WHERE pay.OrderID = oi.OrderID AND pay.PaymentStatus = 'Paid'
           ) THEN oi.Quantity * oi.UnitPrice ELSE 0 END
       ), 0) AS TotalRevenue
FROM Categories ca
LEFT JOIN Products p ON p.CategoryID = ca.CategoryID
LEFT JOIN OrderItems oi ON oi.ProductID = p.ProductID
GROUP BY ca.CategoryID, ca.CategoryName
ORDER BY TotalRevenue DESC, ca.CategoryID;

-- ============================================================================
-- Q10. Which products have the highest and lowest current price within each category, including ties?
-- ============================================================================
SELECT ca.CategoryID, ca.CategoryName,
       p.ProductID, p.ProductName, p.UnitPrice,
       CASE
           WHEN p.UnitPrice = (
               SELECT MIN(p2.UnitPrice) FROM Products p2
               WHERE p2.CategoryID = p.CategoryID
           ) AND p.UnitPrice = (
               SELECT MAX(p3.UnitPrice) FROM Products p3
               WHERE p3.CategoryID = p.CategoryID
           ) THEN 'Highest and lowest'
           WHEN p.UnitPrice = (
               SELECT MAX(p4.UnitPrice) FROM Products p4
               WHERE p4.CategoryID = p.CategoryID
           ) THEN 'Highest'
           ELSE 'Lowest'
       END AS PricePosition
FROM Products p
INNER JOIN Categories ca ON ca.CategoryID = p.CategoryID
WHERE p.UnitPrice = (
          SELECT MAX(p5.UnitPrice) FROM Products p5
          WHERE p5.CategoryID = p.CategoryID
      )
   OR p.UnitPrice = (
          SELECT MIN(p6.UnitPrice) FROM Products p6
          WHERE p6.CategoryID = p.CategoryID
      )
ORDER BY ca.CategoryID, p.UnitPrice DESC, p.ProductID;

-- ============================================================================
-- Q11. What is the monthly collected revenue from payments currently marked Paid?
-- ============================================================================
SELECT DATE_FORMAT(p.PaymentDate, '%Y-%m') AS PaymentMonth,
       COUNT(*) AS PaidPayments,
       SUM(p.Amount) AS TotalCollected
FROM Payments p
WHERE p.PaymentStatus = 'Paid'
GROUP BY DATE_FORMAT(p.PaymentDate, '%Y-%m')
ORDER BY PaymentMonth;

-- ============================================================================
-- Q12. Which employees have been assigned the highest number of orders?
-- ============================================================================
SELECT e.EmployeeID, e.FullName, COUNT(o.OrderID) AS TotalOrders
FROM Employees e
LEFT JOIN Orders o ON o.EmployeeID = e.EmployeeID
GROUP BY e.EmployeeID, e.FullName
ORDER BY TotalOrders DESC, e.EmployeeID;

-- ============================================================================
-- Q13. Which employees have never been assigned any orders?
-- ============================================================================
SELECT e.EmployeeID, e.FullName
FROM Employees e
LEFT JOIN Orders o ON o.EmployeeID = e.EmployeeID
WHERE o.OrderID IS NULL
ORDER BY e.EmployeeID;

-- ============================================================================
-- Q14. What is the total amount collected through payments currently marked Paid?
-- ============================================================================
SELECT COALESCE(SUM(p.Amount), 0) AS TotalCollected
FROM Payments p
WHERE p.PaymentStatus = 'Paid';

-- ============================================================================
-- Q15. How many payment attempts have been recorded for each payment method?
-- ============================================================================
SELECT p.PaymentMethod, COUNT(*) AS PaymentAttempts
FROM Payments p
GROUP BY p.PaymentMethod
ORDER BY PaymentAttempts DESC, p.PaymentMethod;

-- ============================================================================
-- Q16. Which orders have no payment currently marked Paid?
-- ============================================================================
SELECT o.OrderID, o.CustomerID, o.OrderStatus
FROM Orders o
LEFT JOIN Payments p
       ON p.OrderID = o.OrderID AND p.PaymentStatus = 'Paid'
WHERE p.PaymentID IS NULL
ORDER BY o.OrderID;

-- ============================================================================
-- Q17. Which shipping carriers have delivered the most orders?
-- ============================================================================
SELECT s.Carrier, COUNT(DISTINCT s.OrderID) AS TotalDeliveredOrders
FROM Shipments s
WHERE s.ShipmentStatus = 'Delivered'
GROUP BY s.Carrier
ORDER BY TotalDeliveredOrders DESC, s.Carrier;

-- ============================================================================
-- Q18. What is the average shipping-to-delivery time in hours for each carrier?
-- ============================================================================
SELECT s.Carrier,
       ROUND(AVG(TIMESTAMPDIFF(SECOND, s.ShipmentDate, s.DeliveredAt)
                 / 3600.0), 2) AS AverageDeliveryTimeHours
FROM Shipments s
WHERE s.ShipmentStatus = 'Delivered'
  AND s.ShipmentDate IS NOT NULL
  AND s.DeliveredAt IS NOT NULL
GROUP BY s.Carrier
ORDER BY AverageDeliveryTimeHours, s.Carrier;

-- ============================================================================
-- Q19. Which customers have Paid spending above the average spending of all customers, including zero-spending customers?
-- ============================================================================
SELECT c.CustomerID, c.FirstName, c.LastName,
       COALESCE(SUM(CASE WHEN p.PaymentStatus = 'Paid'
                         THEN p.Amount ELSE 0 END), 0) AS TotalSpent
FROM Customers c
LEFT JOIN Orders o ON o.CustomerID = c.CustomerID
LEFT JOIN Payments p ON p.OrderID = o.OrderID
GROUP BY c.CustomerID, c.FirstName, c.LastName
HAVING COALESCE(SUM(CASE WHEN p.PaymentStatus = 'Paid'
                         THEN p.Amount ELSE 0 END), 0) > (
    SELECT AVG(cs.TotalSpent)
    FROM (
        SELECT c2.CustomerID,
               COALESCE(SUM(CASE WHEN p2.PaymentStatus = 'Paid'
                                 THEN p2.Amount ELSE 0 END), 0) AS TotalSpent
        FROM Customers c2
        LEFT JOIN Orders o2 ON o2.CustomerID = c2.CustomerID
        LEFT JOIN Payments p2 ON p2.OrderID = o2.OrderID
        GROUP BY c2.CustomerID
    ) cs
)
ORDER BY TotalSpent DESC, c.CustomerID;

-- ============================================================================
-- Q20. Which products have Paid sales quantities above the average across all products, including products with zero sales?
-- ============================================================================
SELECT p.ProductID, p.ProductName, SUM(oi.Quantity) AS TotalSalesQuantity
FROM Products p
INNER JOIN OrderItems oi ON oi.ProductID = p.ProductID
WHERE EXISTS (
    SELECT 1 FROM Payments pay
    WHERE pay.OrderID = oi.OrderID AND pay.PaymentStatus = 'Paid'
)
GROUP BY p.ProductID, p.ProductName
HAVING SUM(oi.Quantity) > (
    SELECT AVG(ps.TotalQuantity)
    FROM (
        SELECT p2.ProductID,
               COALESCE(SUM(
                   CASE WHEN EXISTS (
                       SELECT 1 FROM Payments pay2
                       WHERE pay2.OrderID = oi2.OrderID
                         AND pay2.PaymentStatus = 'Paid'
                   ) THEN oi2.Quantity ELSE 0 END
               ), 0) AS TotalQuantity
        FROM Products p2
        LEFT JOIN OrderItems oi2 ON oi2.ProductID = p2.ProductID
        GROUP BY p2.ProductID
    ) ps
)
ORDER BY TotalSalesQuantity DESC, p.ProductID;

-- ============================================================================
-- Q21. Which customers have bought from more than three categories through Delivered, Paid orders shipped to Cairo?
-- ============================================================================
SELECT c.CustomerID, c.FirstName, c.LastName,
       COUNT(DISTINCT p.CategoryID) AS DifferentCategories
FROM Customers c
INNER JOIN Orders o ON o.CustomerID = c.CustomerID
INNER JOIN OrderItems oi ON oi.OrderID = o.OrderID
INNER JOIN Products p ON p.ProductID = oi.ProductID
WHERE o.OrderStatus = 'Delivered'
  AND o.ShippingCity = 'Cairo'
  AND EXISTS (
      SELECT 1 FROM Payments pay
      WHERE pay.OrderID = o.OrderID AND pay.PaymentStatus = 'Paid'
  )
GROUP BY c.CustomerID, c.FirstName, c.LastName
HAVING COUNT(DISTINCT p.CategoryID) > 3
ORDER BY DifferentCategories DESC, c.CustomerID;

-- ============================================================================
-- Q22. Which orders have the highest total item value, regardless of payment or order status?
-- ============================================================================
SELECT o.OrderID, o.CustomerID, o.OrderStatus,
       SUM(oi.Quantity * oi.UnitPrice) AS OrderTotal
FROM Orders o
INNER JOIN OrderItems oi ON oi.OrderID = o.OrderID
GROUP BY o.OrderID, o.CustomerID, o.OrderStatus
ORDER BY OrderTotal DESC, o.OrderID;
-- ============================================================================
-- Q23. Which are the top three highest-priced products in each category, including ties?
-- ============================================================================
SELECT
    ca.CategoryID,
    ca.CategoryName,
    p.ProductID,
    p.ProductName,
    p.UnitPrice
FROM Products p
INNER JOIN Categories ca
    ON ca.CategoryID = p.CategoryID
WHERE (
    SELECT COUNT(*)
    FROM Products p2
    WHERE p2.CategoryID = p.CategoryID
      AND p2.UnitPrice > p.UnitPrice
) < 3
ORDER BY
    ca.CategoryID,
    p.UnitPrice DESC,
    p.ProductID;
-- ============================================================================
-- Q24. Which payment methods have collected the most money through payments currently marked Paid?
-- ============================================================================
SELECT p.PaymentMethod, SUM(p.Amount) AS TotalCollected
FROM Payments p
WHERE p.PaymentStatus = 'Paid'
GROUP BY p.PaymentMethod
ORDER BY TotalCollected DESC, p.PaymentMethod;

-- ============================================================================
-- Q25. How many shipments are recorded under each shipment status?
-- ============================================================================
SELECT s.ShipmentStatus, COUNT(*) AS TotalShipments
FROM Shipments s
GROUP BY s.ShipmentStatus
ORDER BY TotalShipments DESC, s.ShipmentStatus;
