# 🛒 E-Commerce Order Management System

MySQL database project with stored procedures, triggers, and functions.

## 📋 Features
- 6 Tables with PK & FK relationships
- 3 Triggers (auto stock update, audit log, cancel restore)
- 5 Stored Procedures (add customer, add product, place order, update status, cancel)
- 1 Function (customer revenue)
- 6 Reporting Queries (JOINs, revenue, low stock)

## 🗂️ Tables
| Table | Description |
|-------|-------------|
| customers | Customer details |
| products | Product & stock info |
| orders | Order records |
| order_items | Items in each order |
| inventory_log | Auto stock change log |
| order_audit | Auto status change log |

## ▶️ How to Run
1. Open MySQL Workbench
2. File → Open SQL Script → select `ecommerce_mysql.sql`
3. Press CTRL+SHIFT+ENTER

## 👤 Author
Dipak kumar saha
