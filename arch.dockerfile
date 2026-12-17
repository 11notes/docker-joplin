# ╔═════════════════════════════════════════════════════╗
# ║                       SETUP                         ║
# ╚═════════════════════════════════════════════════════╝
# GLOBAL
  ARG APP_UID=1000 \
      APP_GID=1000 \
      APP_GO_VERSION=0

# APP
  ARG BUILD_SRC=https://github.com/laurent22/joplin.git \
      BUILD_ROOT=/src \
      BUILD_IMAGE=lts-alpine

# :: FOREIGN IMAGES
  FROM 11notes/util AS util
  FROM 11notes/util:bin AS util-bin
  FROM 11notes/distroless AS distroless
  FROM 11notes/distroless:noded-stable AS distroless-node
  FROM 11notes/distroless:localhealth AS distroless-localhealth


# ╔═════════════════════════════════════════════════════╗
# ║                      SOURCE                         ║
# ╚═════════════════════════════════════════════════════╝
  FROM node:${BUILD_IMAGE} AS source
  ARG BUILD_SRC \
      APP_VERSION \
      BUILD_ROOT
  COPY --from=util / /

  RUN set -ex; \
    eleven cve prepare;

  RUN set -ex; \
    eleven git clone ${BUILD_SRC} v${APP_VERSION} ${BUILD_ROOT};

  COPY ./build/joplin ${BUILD_ROOT}

  RUN set -ex; \
    cd ${BUILD_ROOT}/packages; \
    for PACKAGE in *; do \
      case ${PACKAGE} in \
        turndown|turndown-plugin-gfm|fork-htmlparser2|server|fork-sax|fork-uslug|htmlpack|renderer|tools|utils|lib);; \
        *) rm -rf ${BUILD_ROOT}/packages/${PACKAGE};; \
      esac; \
    done;

  RUN set -ex; \
    # remove onenote-converter
    FILE=${BUILD_ROOT}/packages/lib/package.json; \
    sed -i '/onenote-converter/d' \
      "${FILE}"; \
    if grep -n 'onenote-converter' "${FILE}"; then exit 1; fi;

  RUN set -ex; \
    # fix most CVE
    GRYPE_SKIP="sharp,tar@6" GRYPE_ALLOW_MAJOR="tar" eleven cve node ${BUILD_ROOT};

  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    # fix es5 pinning
    node -e "const fs=require('fs'),p=JSON.parse(fs.readFileSync('package.json','utf8')),r=(p.resolutions??={});for(const k of Object.keys(r))if(k.startsWith('es5-ext@'))r[k]='0.10.64';r['es5-ext']='0.10.64';fs.writeFileSync('package.json',JSON.stringify(p,null,2))";


# ╔═════════════════════════════════════════════════════╗
# ║                       BUILD                         ║
# ╚═════════════════════════════════════════════════════╝
# :: ENTRYPOINT
  FROM 11notes/go:${APP_GO_VERSION} AS entrypoint
  ARG APP_GO_VERSION
  COPY --from=util-bin / /
  COPY ./build/go/entrypoint /go/entrypoint
  RUN set -eux; \
    eleven go build-entrypoint;


# :: JOPLIN
  FROM node:${BUILD_IMAGE} AS build
  COPY --from=util-bin / /
  COPY --from=source /src /src
  ARG APP_VERSION \
      BUILD_SRC \
      BUILD_ROOT

  RUN set -ex; \
    apk --update --no-cache add \
      git \
      grep \
      python3;

  RUN set -ex; \
    npm install -g npm; \
    npm install -g corepack; \
    corepack enable;

  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    # modifications for silent health check (no log, no error)
    sed -i "s/const host1 = (new URL(requestOrigin)).host;/if(requestOrigin.match('127.0.0.1')){return(true)}; const host1 = (new URL(requestOrigin)).host;/" ./packages/server/src/utils/routeUtils.ts; \
    sed -i 's|ctx.joplin.appLogger().info(`${ctx.request.method} ${ctx.path} (${ctx.response.status}) (${requestDuration}ms)`);|if(!ctx.path.match(`/api/ping`)){ctx.joplin.appLogger().info(`${ctx.request.method} ${ctx.path} (${ctx.response.status}) (${requestDuration}ms)`);}|' ./packages/server/src/middleware/routeHandler.ts;

  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    # set temp to actual /tmp for temporary files and log files
    sed -i 's#${rootDir}/temp#/tmp#' ./packages/server/src/config.ts; \
    sed -i 's#${rootDir}/logs#/tmp#' ./packages/server/src/config.ts;

  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    BUILD_SEQUENCIAL=1 \
      yarn install \
        --refresh-lockfile \
        --inline-builds;

  RUN set -ex; \
    cd ${BUILD_ROOT}/packages/server; \
    yarn build;

  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    yarn workspaces focus @joplin/server \
      --production;

  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    find . -type d -path '*/node_modules/tar' -prune -exec rm -rf {} +; \
    cd packages/server; \
    node -e "const s=require('sqlite3');new s.Database(':memory:').get('select 1',(e)=>{if(e)throw e;console.log('sqlite3 ok')})";

  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    rm -rf packages/tools; \
    yarn cache clean \
      --all; \
    find packages -type d \( -name test -o -name tests -o -name __tests__ \) -prune -exec rm -rf {} +; \
    find packages -type f \( -name "*.map" -o -name "*.md" \) -delete;

# :: FILE-SYSTEM
  FROM alpine AS file-system
  ARG APP_ROOT
  RUN set -ex; \
    mkdir -p /distroless${APP_ROOT}/etc; \
    mkdir -p /distroless${APP_ROOT}/var;


# ╔═════════════════════════════════════════════════════╗
# ║                       IMAGE                         ║
# ╚═════════════════════════════════════════════════════╝
# :: HEADER
  FROM scratch

  # :: default arguments
    ARG TARGETPLATFORM \
        TARGETOS \
        TARGETARCH \
        TARGETVARIANT \
        APP_IMAGE \
        APP_NAME \
        APP_VERSION \
        APP_ROOT \
        APP_UID \
        APP_GID \
        APP_NO_CACHE \
        BUILD_ROOT

  # :: default environment
    ENV APP_IMAGE=${APP_IMAGE} \
        APP_NAME=${APP_NAME} \
        APP_VERSION=${APP_VERSION} \
        APP_ROOT=${APP_ROOT}

  # :: app specific environment
    ENV NODE_ENV=production \
        RUNNING_IN_DOCKER=1 \
        MAX_TIME_DRIFT=0 \
        DB_CLIENT="pg" \
        POSTGRES_DATABASE="postgres" \
        POSTGRES_USER="postgres" \
        POSTGRES_HOST="postgres" \
        STORAGE_DRIVER="Type=Filesystem;Path=${APP_ROOT}/var" \
        SAML_IDP_CONFIG_FILE="${APP_ROOT}/etc/idp.xml" \
        SAML_SP_CONFIG_FILE="${APP_ROOT}/etc/sp.xml"

  # :: multi-stage
    COPY --from=distroless / /
    COPY --from=distroless-node / /
    COPY --from=distroless-localhealth / /
    COPY --from=entrypoint /distroless/ /
    COPY --from=build --chown=${APP_UID}:${APP_GID} ${BUILD_ROOT}/packages /opt/joplin
    COPY --from=file-system --chown=${APP_UID}:${APP_GID} /distroless/ /

# :: PERSISTENT DATA
  VOLUME ["${APP_ROOT}/etc", "${APP_ROOT}/var"]

# :: MONITORING
  HEALTHCHECK --interval=5s --timeout=2s --start-period=5s \
    CMD ["/usr/local/bin/localhealth", "http://127.0.0.1:22300/api/ping"]

# :: EXECUTE
  USER ${APP_UID}:${APP_GID}
  ENTRYPOINT ["/usr/local/bin/entrypoint"]