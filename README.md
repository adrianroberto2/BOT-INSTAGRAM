# ig-comment-autoreply

Microserviço Node.js + Express que, quando alguém comenta uma palavra-chave (ex.: "quero") numa publicação do Instagram:

1. Envia um **Direct** usando **Private Reply** (`POST /v24.0/<IG_ACCOUNT_ID>/messages` com `recipient.comment_id`).
2. Responde **publicamente** o comentário somente após confirmação do Private Reply (`POST /v24.0/<COMMENT_ID>/replies`).

Usa exclusivamente a **Instagram Graph API oficial**; a versão padrão é `v24.0` e pode ser alterada por `GRAPH_API_VERSION`.

## Proteções incluídas

| Proteção | Como funciona |
|---|---|
| Resposta 200 imediata | `POST /webhook` responde `200` antes de processar, para a Meta não reenviar |
| Anti-loop | Ignora comentários cujo `from.id` seja igual a `IG_ACCOUNT_ID` |
| Idempotência | `Set` de `comment_id` com TTL de 10 min e limpeza automática |
| Filtro de palavra-chave | Ignora maiúsculas/minúsculas, espaços extras, acentos e pontuação; casa por palavra inteira |
| Filtro por post | Se `TARGET_MEDIA_ID` estiver preenchido, só essa publicação é atendida |
| Assinatura HMAC | Se `APP_SECRET` estiver preenchido, valida `X-Hub-Signature-256` |
| Retry | Backoff exponencial em rate limit (códigos 4/17/32/613), 5xx e falhas de rede |
| Logs | JSON estruturado com `code`, `error_subcode`, `fbtrace_id` e uma dica de correção |

## Estrutura

```
.
├── .env.example
├── Dockerfile
├── package.json
├── README.md
└── src/
    └── index.js
```

---

## 1. Configurar o app no Meta for Developers

### Pré-requisitos
- Conta do Instagram **Profissional** (Empresa ou Criador).
- Essa conta **vinculada a uma Página do Facebook**.
- No app do Instagram: *Configurações > Privacidade > Mensagens > Ferramentas conectadas* → ative **"Permitir acesso às mensagens"**.

### Passo a passo
1. Acesse <https://developers.facebook.com/apps> → **Criar app** → tipo **Empresa (Business)**.
2. Adicione os produtos **Instagram** (configuração da API com login do Facebook) e **Webhooks**.
3. Permissões necessárias (em *Casos de uso / Permissões*):
   - `instagram_basic`
   - `instagram_manage_comments`
   - `instagram_manage_messages`
   - `pages_manage_metadata`
   - `pages_show_list`
   - `pages_read_engagement`
4. **Gerar o token**: no [Graph API Explorer](https://developers.facebook.com/tools/explorer/), selecione o app, marque as permissões acima, gere um *User Token* e troque por um **Page Access Token de longa duração**:
   ```bash
   # 1) User token curto -> longo
   curl "https://graph.facebook.com/v21.0/oauth/access_token?grant_type=fb_exchange_token&client_id=APP_ID&client_secret=APP_SECRET&fb_exchange_token=USER_TOKEN_CURTO"

   # 2) Page token (não expira se gerado a partir de um user token longo)
   curl "https://graph.facebook.com/v21.0/me/accounts?access_token=USER_TOKEN_LONGO"
   ```
   O `access_token` da sua Página é o `IG_ACCESS_TOKEN`.
5. **Descobrir o `IG_ACCOUNT_ID`**:
   ```bash
   curl "https://graph.facebook.com/v21.0/PAGE_ID?fields=instagram_business_account&access_token=PAGE_TOKEN"
   ```
6. **Inscrever a Página nos webhooks** (necessário para os eventos chegarem):
   ```bash
   curl -X POST "https://graph.facebook.com/v21.0/PAGE_ID/subscribed_apps?subscribed_fields=feed&access_token=PAGE_TOKEN"
   ```
7. Em **Webhooks**, escolha o objeto **Instagram**, informe:
   - **Callback URL**: `https://SEU-DOMINIO/webhook`
   - **Verify Token**: o mesmo valor de `VERIFY_TOKEN`

   Clique em **Verificar e salvar**, depois **assine o campo `comments`**.
8. **Modo do app**:
   - Em **Desenvolvimento**, só chegam eventos de usuários com função no app (administradores, desenvolvedores, testadores). Teste comentando com uma dessas contas.
   - Para o público em geral, coloque o app em **Live** e passe pela **Análise do app** para `instagram_manage_messages` e `instagram_manage_comments` (Acesso Avançado).

### Descobrir o `TARGET_MEDIA_ID` (opcional)
```bash
curl "https://graph.facebook.com/v21.0/IG_ACCOUNT_ID/media?fields=id,caption,permalink&access_token=PAGE_TOKEN"
```

---

## 2. Rodar localmente

```bash
cp .env.example .env     # no Windows: copy .env.example .env
# edite o .env com seus valores
npm install
npm start
```

Teste rápido:
```bash
curl http://localhost:3000/health
curl "http://localhost:3000/webhook?hub.mode=subscribe&hub.verify_token=SEU_VERIFY_TOKEN&hub.challenge=12345"
# deve retornar: 12345
```

### Expor para a internet (a Meta exige HTTPS)

**ngrok**
```bash
ngrok http 3000
# use https://xxxx.ngrok-free.app/webhook como Callback URL
```

**cloudflared**
```bash
cloudflared tunnel --url http://localhost:3000
# use https://xxxx.trycloudflare.com/webhook como Callback URL
```

A URL muda a cada execução nos planos gratuitos: atualize a Callback URL no painel quando isso acontecer.

### Simular um webhook de comentário
Sem `APP_SECRET` definido, você pode enviar um payload falso:

```bash
curl -X POST http://localhost:3000/webhook \
  -H "Content-Type: application/json" \
  -d '{
    "object": "instagram",
    "entry": [{
      "id": "IG_ACCOUNT_ID",
      "time": 1733000000,
      "changes": [{
        "field": "comments",
        "value": {
          "id": "17865799348089039",
          "text": "Eu QUERO!!",
          "from": { "id": "1234567890", "username": "cliente_teste" },
          "media": { "id": "17999999999999999", "media_product_type": "FEED" }
        }
      }]
    }]
  }'
```

Os logs mostram a palavra-chave detectada e o resultado das chamadas. Com um `comment_id` falso, a Graph API retorna erro `100`, o que já prova que a requisição chegou à Meta. Para testar de verdade, comente na publicação com uma conta que tenha função no app.

Também é possível usar o botão **Testar** do campo `comments` no painel de Webhooks.

Com `APP_SECRET` preenchido, payloads sem assinatura válida recebem `401`.

---

## 3. Deploy no Railway

1. Suba o projeto para um repositório no GitHub (o `.env` está no `.gitignore`).
2. No Railway: **New Project → Deploy from GitHub repo**. O `Dockerfile` é detectado automaticamente.
3. Em **Variables**, cadastre todas as variáveis do `.env.example` (não precisa definir `PORT`; o Railway injeta).
4. Em **Settings → Networking → Generate Domain** para obter a URL pública.
5. Configure `https://SEU-APP.up.railway.app/webhook` como Callback URL no painel da Meta.

Sem Railway, com Docker:
```bash
docker build -t ig-comment-autoreply .
docker run --env-file .env -p 3000:3000 ig-comment-autoreply
```

---

## Limitações da API (comportamento da Meta)

- **Uma Private Reply por comentário**, e só para comentários com **até 7 dias**.
- Depois que o usuário responde o Direct, abre-se a janela padrão de 24h de mensagens.
- A deduplicação fica **em memória**: se rodar mais de uma réplica, ou se o processo reiniciar, ela não é compartilhada. A própria Meta recusa uma segunda Private Reply para o mesmo comentário (erro `2534022`), mas a resposta pública poderia duplicar. Para múltiplas réplicas, troque o `Set` por Redis com `SET NX EX 600`.

## Erros comuns

| Código | Significado | Ação |
|---|---|---|
| `190` | Token inválido/expirado | Gere um novo Page Access Token de longa duração |
| `10` / `200` | Permissão ausente | Reautorize com as permissões listadas; confira o modo do app |
| `100` | Parâmetro inválido | Comentário apagado, ID errado ou mensagem vazia |
| `551` | Usuário indisponível | O usuário não pode receber mensagens |
| `2534022` | Fora da janela | Comentário com mais de 7 dias ou Private Reply já enviada |
| `4` / `17` / `32` / `613` | Rate limit | Retry automático com backoff |
