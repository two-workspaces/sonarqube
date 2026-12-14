# SonarQube Community Build from its official image (Eclipse Temurin JDK on Ubuntu, with the
# embedded Elasticsearch). Bump the tag to upgrade: the wrapper starts SonarQube's database
# migration itself when a new version needs one.
FROM sonarqube:26.12.0.136340-community

USER root

# Railway wrapper: checks, first-start admin password, notice page (see railway/entrypoint.sh).
COPY railway/ /usr/local/share/railway/
RUN chmod 0755 /usr/local/share/railway/entrypoint.sh /usr/local/share/railway/notice.pl \
 && perl -c /usr/local/share/railway/notice.pl \
 && bash -n /usr/local/share/railway/entrypoint.sh \
 && javac -d /usr/local/share/railway /usr/local/share/railway/DbCheck.java \
 && rm /usr/local/share/railway/DbCheck.java \
 # Railway gives a service one volume (at /opt/sonarqube/data): extensions/ (plugins installed
 # from the Marketplace) becomes a link into it; the image's copy is kept to seed it.
 && mv /opt/sonarqube/extensions /opt/sonarqube/extensions-image \
 && ln -s /opt/sonarqube/data/extensions /opt/sonarqube/extensions

# Three JVMs plus the launcher sized to run in 2 GB, measured with a 120k-line analysis:
# Serial GC and the C1 compiler only (no memory spikes from C2 compiles), small code caches,
# no heap pre-touch in Elasticsearch, two malloc arenas. Upstream's defaults (1 GB web, 1.5 GB
# compute engine, 512 MB search heaps) need about 3 GB. Raise SONAR_CE_JAVAOPTS for very large
# projects; set any of these as a service variable to override.
ENV SONAR_ES_BOOTSTRAP_CHECKS_DISABLE=true \
    MALLOC_ARENA_MAX=2 \
    SONAR_LAUNCHER_JAVAOPTS="-Xmx32m -Xms16m -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -Xss512k" \
    SONAR_WEB_JAVAOPTS="-Xmx320m -Xms64m -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -XX:ReservedCodeCacheSize=64m -Xss512k" \
    SONAR_CE_JAVAOPTS="-Xmx384m -Xms64m -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -XX:ReservedCodeCacheSize=64m -Xss512k" \
    SONAR_SEARCH_JAVAOPTS="-Xmx256m -Xms256m -XX:MaxDirectMemorySize=64m -XX:-AlwaysPreTouch -XX:-UseG1GC -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -XX:ReservedCodeCacheSize=48m -Xss512k"

ENTRYPOINT ["/usr/local/share/railway/entrypoint.sh"]
CMD []
