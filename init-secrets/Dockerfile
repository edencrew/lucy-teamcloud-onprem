# 빌드 시점의 Alpine 보안 패치를 반영한다(이미지 묶음을 만들 때 --pull --no-cache 로 다시 빌드한다).
FROM docker.io/library/alpine:3.24

RUN apk upgrade --no-cache && apk add --no-cache openssl

COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh

RUN chmod +x /usr/local/bin/docker-entrypoint.sh

ENTRYPOINT ["/bin/sh", "/usr/local/bin/docker-entrypoint.sh"]
