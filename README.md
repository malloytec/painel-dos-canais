# Painel dos Canais

Painel de estúdio para canais do YouTube: visão geral da produção, canais com fluxo e storyboard, Family Golpini, Polark, biblioteca de personagens, animais, objetos e animações, e troca de tema.

É um site estático (HTML + JavaScript, sem etapa de build). Ele salva os dados num banco de dados **Supabase** quando a pessoa entra com a conta. Se o banco não estiver acessível, o painel continua funcionando e salva só no navegador.

## Arquivos

| Arquivo | O que é |
|---|---|
| `index.html` | O painel |
| `golpini.html` | Área de trabalho Family Golpini (aberta dentro do painel) |
| `polark.html` | Área de trabalho Polark (aberta dentro do painel) |
| `animais/` | Fotos dos 95 animais da seção Animais |
| `supabase/schema.sql` | Tabelas, regras de segurança e funções do banco |
| `supabase/teste_seguranca.sql` | Teste das regras de segurança (desfaz tudo no final) |

## Banco de dados (Supabase)

O projeto já existe: **painel-dos-canais** (região São Paulo), na organização **Malloytec Studio**. O endereço e a chave pública estão no topo do bloco `// ---------- banco de dados (Supabase) ----------` dentro de `index.html` (constante `CLOUD`).

A chave que fica no código é a **publishable**, feita para ficar no navegador. Quem protege os dados são as regras RLS do banco. **Nunca** coloque a chave secreta (`sb_secret_...`) nem a senha do banco neste repositório.

### Como os dados ficam guardados

- `workspaces`: o estúdio da equipe.
- `workspace_members`: quem acessa o estúdio, com o papel `owner` (dono), `editor` (lê e salva) ou `viewer` (só lê).
- `documents`: o estado salvo de cada parte, com as chaves `painel`, `golpini` e `polark`, em JSON e com número de versão.
- `document_history`: backup automático das 30 versões anteriores de cada documento. Pode ser restaurado na tela **Conta**.
- `private.allowed_emails`: só esses e-mails conseguem criar conta.

### Regras de segurança

- RLS está ligado em todas as tabelas, e o papel `anon` não tem nenhuma permissão.
- Quem não é membro de um estúdio não vê nem altera nada dele.
- Cada gravação exige a versão certa. Se duas pessoas salvam ao mesmo tempo, nada se perde: a versão anterior vai para o histórico.
- O dono do estúdio não pode ser trocado nem removido.
- Funções auxiliares ficam no schema `private`, fora da API.
- Senhas precisam ter pelo menos 10 caracteres, com letras e números.
- É preciso confirmar o e-mail antes do primeiro acesso.

Para conferir: rode `supabase/teste_seguranca.sql` no SQL Editor. O resultado aparece como mensagem começando com `RESULTADO`, e tudo deve vir `ok`.

### Liberar uma pessoa nova (por exemplo, o sócio)

1. No SQL Editor do Supabase, rode o comando abaixo, trocando pelo e-mail da pessoa:
   ```sql
   insert into private.allowed_emails(email) values ('email.da.pessoa@exemplo.com');
   ```
2. A pessoa abre o painel, clica em **Criar conta**, confirma o e-mail e entra.
3. O dono abre **Conta** no menu do painel, digita o e-mail da pessoa, escolhe **Editor** e clica em **Adicionar**.

### Hospedagem (Firebase)

- Projeto Firebase **PainelStudio** (`painelstudio-app`), endereço **https://painelstudio-app.web.app**.
- Cada envio para a branch `main` publica o site sozinho, pelo workflow `.github/workflows/firebase-hosting.yml`.
- Não há chave guardada no GitHub. O GitHub se identifica no Google Cloud por Workload Identity Federation (pool `github`, provedor `github-actions`), e só este repositório é aceito. Ele usa a conta de serviço `github-deploy`, que só tem os papéis Administrador do Firebase Hosting, Leitor do Firebase e Consumidor do Service Usage.
- `firebase.json` define os cabeçalhos de segurança (CSP, HSTS, X-Frame-Options e outros). Se o painel passar a carregar algo de outro site, libere esse endereço no CSP.

### Ao hospedar o painel

Em **Authentication → URL Configuration** no Supabase:

- **Site URL**: coloque o endereço onde o painel ficou (por exemplo `https://seu-dominio.com/`).
- **Redirect URLs**: adicione o mesmo endereço.

Sem isso, os links de confirmação de e-mail e de recuperação de senha levam para o endereço padrão.

O painel precisa ser servido por HTTPS a partir da raiz dos arquivos, mantendo `golpini.html`, `polark.html` e `animais/` ao lado de `index.html`. Qualquer hospedagem estática serve: GitHub Pages, Vercel, Netlify ou Cloudflare Pages.

## Desenvolvimento

O código fica em `index.html`, escrito em React 18 com `React.createElement`, sem JSX e sem build. React Flow 11 e supabase-js 2.120.0 vêm de CDN com versão fixa.

Para testar localmente, rode `python3 -m http.server` e abra `http://localhost:8000`.
