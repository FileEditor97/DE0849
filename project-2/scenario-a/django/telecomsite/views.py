from django.contrib.auth.decorators import login_required
from django.http import JsonResponse
from django.shortcuts import render
from django.views.decorators.http import require_http_methods, require_safe


@require_safe
def home(request):
    return render(request, "home.html")


@require_safe
def health(request):
    return JsonResponse({"service": "project2-django", "status": "ok", "project": "Telecommunication Security"})


@require_safe
def api_status(request):
    return JsonResponse({"service": "project2-django", "status": "ok", "https": request.is_secure()})


@require_safe
def search(request):
    # q is only echoed back; the template escapes it
    return render(request, "search.html", {"q": request.GET.get("q", "")[:100]})


@login_required
@require_safe
def profile(request):
    return render(request, "profile.html")


@login_required
@require_http_methods(["GET", "HEAD", "POST"])
def feedback(request):
    # Not stored: the page exists to demonstrate an authenticated, CSRF-protected POST
    message = request.POST.get("message", "")[:500] if request.method == "POST" else None
    return render(request, "feedback.html", {"message": message})
