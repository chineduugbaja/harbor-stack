from decimal import Decimal

from django.core.management import call_command
from django.core.management.base import CommandError
from django.test import SimpleTestCase, TestCase, override_settings

from .management.commands.ensure_db_user import _ident
from .models import Order


class HealthTests(TestCase):
    def test_health_is_ok_without_touching_db(self):
        with self.assertNumQueries(0):
            resp = self.client.get("/health")
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(resp.json(), {"status": "ok", "service": "orders-api"})

    @override_settings(ALLOWED_HOSTS=["orders.example.com"])
    def test_health_works_with_alb_target_ip_host_header(self):
        # ALB health checks send the task's private IP as Host.
        resp = self.client.get("/health", HTTP_HOST="10.0.11.23:8000")
        self.assertEqual(resp.status_code, 200)

    @override_settings(ALLOWED_HOSTS=["orders.example.com"])
    def test_other_paths_still_enforce_allowed_hosts(self):
        resp = self.client.get("/orders", HTTP_HOST="evil.example.net")
        self.assertEqual(resp.status_code, 400)

    def test_health_db(self):
        resp = self.client.get("/orders/health/db")
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(resp.json()["database"], "reachable")


class OrdersTests(TestCase):
    def test_empty_list(self):
        resp = self.client.get("/orders")
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(resp.json(), {"count": 0, "orders": []})

    def test_lists_orders_newest_first(self):
        first = Order.objects.create(customer_email="a@example.com", amount=Decimal("1.00"))
        second = Order.objects.create(customer_email="b@example.com", amount=Decimal("2.50"), status="paid")
        body = self.client.get("/orders").json()
        self.assertEqual(body["count"], 2)
        self.assertEqual([o["id"] for o in body["orders"]], [second.id, first.id])
        self.assertEqual(body["orders"][0]["amount"], "2.50")
        self.assertEqual(body["orders"][0]["status"], "paid")

    def test_limit_is_clamped(self):
        Order.objects.bulk_create(Order(customer_email=f"u{i}@example.com", amount=Decimal("1")) for i in range(5))
        self.assertEqual(self.client.get("/orders?limit=2").json()["count"], 2)
        self.assertEqual(self.client.get("/orders?limit=0").json()["count"], 1)
        self.assertEqual(self.client.get("/orders?limit=abc").status_code, 400)

    def test_only_get_allowed(self):
        self.assertEqual(self.client.post("/orders").status_code, 405)

    def test_seed_is_idempotent(self):
        call_command("seed_demo_orders", stdout=open("/dev/null", "w"))
        call_command("seed_demo_orders", stdout=open("/dev/null", "w"))
        self.assertEqual(Order.objects.count(), 3)

    def test_migrate_with_lock_runs(self):
        call_command("migrate_with_lock", stdout=open("/dev/null", "w"), verbosity=0)

    def test_ensure_db_user_skips_without_admin(self):
        # Local/CI have no DB_ADMIN_PASSWORD; command must be a no-op.
        call_command("ensure_db_user", stdout=open("/dev/null", "w"))


class EnsureDbUserTests(SimpleTestCase):
    def test_ident_rejects_unsafe(self):
        with self.assertRaises(CommandError):
            _ident("orders;drop", "DB_USER")
