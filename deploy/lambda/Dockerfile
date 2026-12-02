FROM public.ecr.aws/awsguru/aws-lambda-adapter:1.1.0@sha256:17cfd08eff1dfea3f6a9a1e9c65fdac80aa4919b6085e746615530f43f57d2f1 AS adapter
FROM healthchecks/healthchecks:v5.0.3@sha256:5eb96eb72dc63ac24743f1c0fc4469931155329e05c9781a0809320de0ae479c

COPY --from=adapter --chmod=0755 /lambda-adapter /opt/extensions/lambda-adapter

ARG SITE_VERSION=local

ENV SITE_NAME="Pavlo Healthchecks ${SITE_VERSION}" \
    GUNICORN_PORT=8080 \
    GUNICORN_WORKERS=1 \
    GUNICORN_DISABLE_LOGGING=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    AWS_LWA_PORT=8080 \
    AWS_LWA_READINESS_CHECK_PATH=/health \
    AWS_LWA_READINESS_CHECK_HEALTHY_STATUS=200

WORKDIR /opt/healthchecks

CMD ["gunicorn", "--no-control-socket", "--worker-tmp-dir", "/tmp", "hc.wsgi:application"]
