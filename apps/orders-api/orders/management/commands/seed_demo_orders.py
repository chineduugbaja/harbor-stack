"""Insert a handful of demo orders if the table is empty (local/staging only)."""

from decimal import Decimal

from django.core.management.base import BaseCommand

from orders.models import Order

DEMO = [
    ("ada@example.com", "19.99", Order.Status.PAID),
    ("grace@example.com", "250.00", Order.Status.SHIPPED),
    ("linus@example.com", "5.50", Order.Status.PENDING),
]


class Command(BaseCommand):
    help = "Seed demo orders when the orders table is empty."

    def handle(self, *args, **options):
        if Order.objects.exists():
            self.stdout.write("Orders already present; skipping seed")
            return
        Order.objects.bulk_create(
            Order(customer_email=email, amount=Decimal(amount), status=status) for email, amount, status in DEMO
        )
        self.stdout.write(f"Seeded {len(DEMO)} demo orders")
