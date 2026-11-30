# Sprint 3 — Financeiro e prospecção

## Estado da entrega

Implementação local. Não representa publicação, integração bancária homologada ou aceite em produção.
A chave Google ainda será cadastrada pelo responsável, conforme informado em 27/11/2026.

## Financeiro

- Menu **Financeiro → Contas e fluxo de caixa**, exclusivo do Admin Master ativo/aprovado. Vendedores, inclusive Vendedor Admin, não recebem acesso financeiro.
- Plano de contas e centros de custo com ativação/desativação. Registros referenciados são preservados.
- Contas a pagar/receber, BRL ou USD, em até 120 parcelas mensais. Centavos restantes ficam na última parcela; vencimentos mantêm o dia original, usando o último dia quando necessário.
- Juros simples diários sobre o principal remanescente, contados depois do vencimento ou da última baixa. Multa única sobre o principal em aberto na primeira baixa em atraso. Taxas são escolhidas explicitamente no lançamento; padrão zero. Não há interpretação automática de regras contratuais.
- Valores calculados em PostgreSQL `numeric`; API recebe decimais como strings. Baixas quitam encargos antes do principal; valor maior que o saldo é recusado.
- Baixas totais/parciais com data, origem e identificador de idempotência. Travas de linha impedem sobrepagamento concorrente.
- Histórico e estorno com motivo, em ordem inversa das baixas. Nenhuma baixa é apagada. Cancelar conta exige estornar pagamentos ativos antes.
- Painel por moeda/período: previsto por vencimento, realizado pela data do pagamento, saldo líquido de movimentações do período e saldos em aberto/vencidos. O saldo não é o saldo bancário inicial. Pagamentos estornados não entram no realizado.
- Atualização imediata após operações e consulta periódica a cada 30 segundos. Paginação de 50 parcelas; totais calculados no servidor sobre o período inteiro.
- Não se migram valores históricos sem evidência: a tabela legada `financial` não contém todos os valores necessários. Não há lançamento automático fictício de contratos anteriores.

### Baixas automáticas

O endpoint `finance-payment-events` aceita eventos de um integrador servidor a servidor. Não transfere dinheiro e não consulta banco sozinho. O provedor de cobrança/banco deve ser conectado e homologado antes do uso real.

Configurar `FINANCE_EVENTS_SECRET` com pelo menos 32 caracteres aleatórios, somente no backend e no integrador. Não colocar no Flutter, `.env` versionado ou cliente.

- `POST /functions/v1/finance-payment-events`
- `x-finance-timestamp`: epoch em segundos; janela de cinco minutos.
- `x-finance-signature`: HMAC-SHA256 hexadecimal de `timestamp + '.' + corpo JSON exato`.
- Corpo: `eventId` (UUID estável por pagamento), `installmentId` (UUID da parcela), `amount` (decimal como string), `paidOn` (`YYYY-MM-DD`), `currency` (`BRL` ou `USD`).
- Retries devem reutilizar o mesmo evento/corpo, assinando novamente com timestamp atual. A mesma chave com conteúdo diferente é recusada. Evento já estornado não recria pagamento.
- O backend verifica assinatura, data, moeda, saldo e idempotência antes de gravar. Sem secret configurado, responde 503; assinatura inválida responde 401.

## Prospecção

- Menu **Prospecção de empresas**, para Admin Master, documentação e vendedores ativos/aprovados.
- Consulta oficial **Places API (New)**, por segmento e localização; páginas de até 20 resultados.
- Telefone, endereço, site, avaliações, link para Google Maps e atribuições apresentados quando disponíveis.
- Chave somente na Edge Function. Nenhum scraping e nenhum segredo no binário Flutter.
- Cota de 30 buscas/minuto por usuário, timeout e mensagens para configuração ausente, cota e indisponibilidade.
- Conteúdo do Google apenas na consulta; `Cache-Control: no-store`. Guarda-se o `place_id`, não uma cópia permanente dos dados do Google.
- Vínculo com lead existente ou cadastro dos dados fornecidos pelo contato/obtidos em fonte independente. Cadastro novo começa vazio. Idempotência por usuário/local evita duplicidade.
- A política oficial restringe exportar/armazenar dados de Places; o requisito de enriquecimento é atendido por consulta, sem formar uma base copiada do Google.
  Referência: https://developers.google.com/maps/documentation/places/web-service/policies

## Publicação e homologação

1. Revisar a migration e executar `supabase db push --dry-run` no projeto correto. Depois aplicar as duas migrations datadas de 27/11/2026 pelo fluxo autorizado de publicação.
2. Habilitar **Places API (New)** no Google Cloud e cadastrar a chave restrita ao serviço em `GOOGLE_PLACES_API_KEY`, nos Secrets do Supabase. A conta precisa ter faturamento/cota disponíveis.
3. Publicar `places-search` e `finance-payment-events`. A segunda usa HMAC próprio e tem `verify_jwt=false` explicitamente no `config.toml`; a primeira valida JWT e perfil no servidor.
4. Publicar o painel pelo CI existente. Não ativar a integração Git nativa do Vercel: o projeto precisa do build Flutter.
5. No ambiente de homologação: criar plano/centro, lançar recebimento e despesa, testar centavos/vencimentos, parcial, quitação, estorno e cancelamento. Conferir acesso negado a vendedor e Vendedor Admin.
6. Com a chave disponível: buscar empresa real, conferir resultados/atribuições, vincular oportunidade e verificar o lead no CRM.
7. Conectar o integrador financeiro ao formato assinado; validar evento, retry, moeda incorreta e assinatura inválida em sandbox. Não enviar recibos reais antes desse teste.

## Validação automatizada

- `flutter test`: suíte do painel, incluindo entrada monetária, papéis, baixa parcial, consulta do Google, configuração ausente e layout em celular.
- `flutter analyze --no-fatal-infos --no-fatal-warnings`: sem erros; avisos de código legado são tolerados pelo CI existente.
- `node --test supabase/tests/sales_flow.test.mjs supabase/tests/sprint3.test.mjs supabase/tests/places.test.mjs supabase/tests/finance_events.test.mjs`: PostgreSQL local PGlite e adaptadores HTTP/assinatura simulados. Os testes não acessam Google nem contas bancárias reais.
- O workflow `supabase-db-check.yml` inclui a nova suíte.

## Resultado local — 27/11/2026

- 99 testes do painel aprovados, incluindo cadastro parcelado, baixa parcial, carregamento por link direto, Google sem chave e responsividade.
- 19 testes de banco/adaptadores aprovados, incluindo a suíte anterior de vendas.
- Análise Flutter concluída sem erros e sem novos apontamentos nos arquivos da sprint. Permanecem os avisos do código legado.
- Build web release gerado com sucesso. A compilação padrão JavaScript passou; os avisos legados da tentativa opcional de Wasm não indicam suporte Wasm homologado.
- As duas Edge Functions passaram em `deno check` com a dependência Supabase fixada na versão testada.
- Capturas de telas em desktop/celular inspecionadas com dados simulados. Isso não é evidência de operação em produção.
- Não executados: dry-run remoto/aplicação de migrations, deploy, busca real com chave Google e homologação com provedor de cobrança. Esses pontos seguem pendentes operacionais.
