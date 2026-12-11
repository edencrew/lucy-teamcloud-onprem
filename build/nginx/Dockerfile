# 공식 nginx 이미지에 빌드 시점의 Alpine 보안 패치를 반영한다.
# FROM 태그와 Compose 의 image 태그(lucy-teamcloud-onprem-nginx:<태그>)는 같아야 한다.
FROM docker.io/library/nginx:1.30.9-alpine
RUN apk upgrade --no-cache
