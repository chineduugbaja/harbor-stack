from django.http import JsonResponse


class HealthCheckMiddleware:
    """Answer GET /health before host validation and before touching the DB.

    /health is a *liveness* check used by the ALB target group: it reports that
    the process can serve HTTP. It deliberately does not query MySQL, so a
    database blip does not make the ALB pull every task out of service at once
    (which would turn a degraded DB into a total outage and trigger task churn).
    Database reachability is exposed separately on /health/db for smoke tests.
    """

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        if request.path == "/health" and request.method in ("GET", "HEAD"):
            return JsonResponse({"status": "ok", "service": "orders-api"})
        return self.get_response(request)
