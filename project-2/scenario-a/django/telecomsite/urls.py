from django.contrib import admin
from django.contrib.auth import views as auth_views
from django.urls import path

from . import views

urlpatterns = [
    path("", views.home),
    path("health/", views.health),
    path("api/status/", views.api_status),
    path("search/", views.search),
    path("accounts/login/", auth_views.LoginView.as_view()),
    path("accounts/logout/", auth_views.LogoutView.as_view()),  # POST only
    path("profile/", views.profile),
    path("feedback/", views.feedback),
    path("admin/", admin.site.urls),
]
