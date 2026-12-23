# RepoPrint

Junta o backend e o frontend como submódulos e o Docker Compose que sobe tudo.

## Arrancar

```sh
git clone --recurse-submodules git@github.com:GitRepoPrint/RepoPrint.git
cd RepoPrint
cp .env.example .env        # preencher as palavras-passe e secrets
docker compose up --build   # http://localhost:3000
```

Depois de um pull: `git submodule update --init --recursive`.

`docker compose down` mantém os dados; `docker compose down -v` apaga-os.

## Onde está o resto

| Ficheiro | O quê |
| --- | --- |
| `.env.example` | variáveis de desenvolvimento |
| `docker-compose.prod.yml`, `prod.env.example` | produção, com as imagens do GHCR |
| `.github/workflows/cd.yml` | deploy, com push para `development` (compose, Keycloak, Mongo) ou à mão |
| `keycloak/README.md` | realm, login e tema |
| `docs/dfd-schema.md` | contrato do diagrama |
| `docs/history.md` | histórico de análises |
| `NOTICE.md` | licenças de terceiros |

## Produção

Cada OAuth App do GitHub tem um só callback, por isso produção precisa das suas: `<APP_PUBLIC_URL>/api/github/callback` para o
"Connect GitHub" e `<KEYCLOAK_PUBLIC_BASE_URL>/realms/repoprint/broker/github/endpoint` para o login com GitHub. O realm só se
importa uma vez: depois disso, o client id e o secret do login mudam-se na consola do Keycloak.

Uma imagem nova do backend ou do frontend só chega ao servidor quando o workflow de deploy corre (à mão, se nada mais mudou).
