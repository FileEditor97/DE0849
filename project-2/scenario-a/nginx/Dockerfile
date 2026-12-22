FROM nginx:1.31.11-alpine
RUN apk add --no-cache iproute2
COPY default.conf /etc/nginx/conf.d/default.conf
# Replies to UE addresses go back through the UPF (no NAT)
CMD ["sh", "-c", "ip route replace 10.45.0.0/16 via 10.20.6.14 && exec nginx -g 'daemon off;'"]
