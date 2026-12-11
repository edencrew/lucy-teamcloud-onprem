# 공식 Mosquitto 이미지에 빌드 시점의 Alpine 보안 패치를 반영한다.
# FROM 태그와 Compose 의 image 태그(lucy-teamcloud-onprem-mosquitto:<태그>)는 같아야 한다.
FROM docker.io/library/eclipse-mosquitto:2.0.23
RUN apk upgrade --no-cache
