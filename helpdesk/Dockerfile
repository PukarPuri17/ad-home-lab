# osTicket supports PHP 8.2 to 8.4; Ubuntu 26.04 ships 8.5, so PHP is pinned here.
FROM php:8.4-apache

ARG OSTICKET_VERSION=1.18.5
ARG OSTICKET_SHA256=f4babd1a60e83710a3e5b78ac2c53ab48b5d84ff1a0b73722a20269ede89f27b

RUN apt-get update \
 && apt-get install -y --no-install-recommends unzip libpng-dev libjpeg-dev libicu-dev libzip-dev \
 && docker-php-ext-configure gd --with-jpeg \
 && docker-php-ext-install -j2 mysqli gd intl gettext zip opcache \
 && rm -rf /var/lib/apt/lists/* \
 && cp "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini" \
 && a2enmod ssl rewrite headers

RUN curl -fsSL --retry 5 --retry-all-errors -o /tmp/ost.zip "https://github.com/osTicket/osTicket/releases/download/v${OSTICKET_VERSION}/osTicket-v${OSTICKET_VERSION}.zip" \
 && echo "${OSTICKET_SHA256}  /tmp/ost.zip" | sha256sum -c - \
 && unzip -q /tmp/ost.zip 'upload/*' -d /tmp && cp -a /tmp/upload/. /var/www/html/ \
 && cp /var/www/html/include/ost-sampleconfig.php /usr/local/share/ost-sampleconfig.php \
 && ln -s /config/ost-config.php /var/www/html/include/ost-config.php \
 && rm -rf /tmp/ost.zip /tmp/upload

COPY apache.conf /etc/apache2/sites-enabled/000-default.conf
COPY automation.php /var/www/html/api/automation.php
COPY setup.php /opt/helpdesk/setup.php
