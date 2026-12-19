ARG NODE_TAG=26.15.1-alpine3.24

FROM node:${NODE_TAG} AS build
WORKDIR /app
COPY index.js index.test.js ./
RUN node --test

FROM node:${NODE_TAG} AS runtime
ENV NODE_ENV=production
WORKDIR /app
COPY --from=build /app/index.js ./
ARG GIT_SHA=dev
ENV GIT_SHA=${GIT_SHA}
USER node
EXPOSE 3000
CMD ["node", "index.js"]
