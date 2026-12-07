// Corre uma única vez, quando o volume de dados do MongoDB é criado (a imagem oficial executa tudo o que está em docker-entrypoint-initdb.d).
// Cria o utilizador que o backend usa: só pode ler e escrever na base de dados do histórico. O administrador (MONGO_ROOT_*) fica para
// operações de manutenção e nunca é dado à aplicação.
const database = process.env.MONGO_DB || "repoprint";

db.getSiblingDB(database).createUser({
  user: process.env.MONGO_APP_USER || "repoprint",
  pwd: process.env.MONGO_APP_PASSWORD,
  roles: [{ role: "readWrite", db: database }],
});
