import logging

from django.db import connection
from django.http import JsonResponse
from django.views.decorators.http import require_GET

from .models import Order

logger = logging.getLogger(__name__)

MAX_LIMIT = 100


@require_GET
def list_orders(request):
    try:
        limit = int(request.GET.get("limit", 20))
    except ValueError:
        return JsonResponse({"error": "limit must be an integer"}, status=400)
    limit = max(1, min(limit, MAX_LIMIT))

    orders = [o.to_dict() for o in Order.objects.all()[:limit]]
    return JsonResponse({"count": len(orders), "orders": orders})


@require_GET
def health_db(request):
    """Readiness-style check: verifies the app can reach MySQL."""
    try:
        with connection.cursor() as cursor:
            cursor.execute("SELECT 1")
            cursor.fetchone()
    except Exception:  # noqa: BLE001 - report any DB failure as unhealthy
        logger.exception("database health check failed")
        return JsonResponse({"status": "error", "database": "unreachable"}, status=503)
    return JsonResponse({"status": "ok", "database": "reachable"})
