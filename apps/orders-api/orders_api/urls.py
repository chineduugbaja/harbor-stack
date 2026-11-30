from django.urls import path

from orders import views

# The ALB forwards /orders and /orders/* unchanged, so routes live under /orders.
# /health (liveness) is served by HealthCheckMiddleware.
urlpatterns = [
    path("orders", views.list_orders, name="list-orders"),
    path("orders/health/db", views.health_db, name="health-db"),
    path("health/db", views.health_db),
]
