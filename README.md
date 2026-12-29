# Canastra Score

Placar compartilhado de Canastra para dois jogadores, otimizado para celular.

## Desenvolvimento

Requisitos: Node.js 20 ou superior.

```bash
npm install
cp .env.example .env.local
npm run dev
```

Configure as variáveis:

- `VITE_SUPABASE_URL`
- `VITE_SUPABASE_PUBLISHABLE_KEY`

A chave publishable é pública e pode ser usada no navegador. Nunca coloque uma chave secret/service-role no frontend.

## Publicação

O projeto Vercel `canastra-score` está conectado ao repositório GitHub `dumdnz/canastra-score`. A branch `main` é a branch de produção. Cada push nessa branch inicia uma publicação automática.

## Backend

O backend usa funções RPC e tabelas isoladas no schema privado `canastra_private` do Supabase. Cada jogador mantém um token de acesso local no navegador; o código de convite é usado apenas para ocupar a segunda vaga da partida.

As migrações SQL aplicadas estão versionadas em `supabase/migrations/`. O acesso direto às tabelas é bloqueado; as funções RPC validam o token do jogador antes de consultar ou alterar a partida. As alterações são transmitidas por Supabase Realtime.

O banco foi validado com testes de criação, entrada do segundo jogador, inclusão, edição, exclusão e leitura de rodadas, além de um teste de bloqueio para token inválido.
