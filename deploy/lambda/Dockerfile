FROM public.ecr.aws/awsguru/aws-lambda-adapter:1.1.0@sha256:17cfd08eff1dfea3f6a9a1e9c65fdac80aa4919b6085e746615530f43f57d2f1 AS adapter

FROM healthchecks/healthchecks:v5.0.3@sha256:5eb96eb72dc63ac24743f1c0fc4469931155329e05c9781a0809320de0ae479c

COPY --from=adapter --chmod=0755 /lambda-adapter /opt/extensions/lambda-adapter

USER root
ARG SITE_VERSION=local

RUN apt-get -o Acquire::Retries=3 -o APT::Update::Error-Mode=any update \
    && DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=3 upgrade -y --with-new-pkgs \
    && dpkg-query -W libssl3t64 openssl openssl-provider-legacy \
    && rm -rf /var/lib/apt/lists/*

RUN python -m pip install --no-cache-dir --only-binary=:all: --no-deps oauthlib==4.0.1 \
    && python -m pip install --no-cache-dir --only-binary=:all: boto3==1.44.19 \
    && python -m pip check \
    && python -c "import boto3, psycopg" \
    && python -m pip uninstall -y pip \
    && rm -rf /usr/local/lib/python3.14/ensurepip/_bundled

COPY --chmod=0644 deploy/lambda/manage_wsgi.py /opt/healthchecks/manage_wsgi.py
COPY --chmod=0644 deploy/lambda/rds-us-east-1.crt /opt/healthchecks/rds-us-east-1.crt

COPY --chmod=0644 deploy/lambda/send_email_inline.py /tmp/send_email_inline.py
RUN python /tmp/send_email_inline.py && rm /tmp/send_email_inline.py

USER hc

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

COPY --chmod=0644 deploy/lambda/web_wsgi.py /opt/healthchecks/web_wsgi.py

COPY --chmod=0644 deploy/lambda/worker_wsgi.py /opt/healthchecks/worker_wsgi.py
