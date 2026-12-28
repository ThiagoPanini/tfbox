# Uma versão do segredo para cada chave que o Terraform escreve

## Contexto

Um segredo de aplicação mistura chaves de origens diferentes: umas o módulo sorteia, outras alguém escreve por fora e outras quem chama entrega. Num JSON só, gravado pelo Terraform, cada `apply` que muda algo apaga o que alguém escreveu no console. E o argumento `secret_string` do provider deixa o valor no state.

Três fatos da AWS abrem outra saída: uma versão com rótulo nunca é apagada, escrever uma versão com rótulo próprio não muda a atual, a não ser que seja a primeira do segredo, e o ECS aceita a chave do JSON junto do ID da versão.

## Decisão

**Cada chave que o Terraform escreve mora numa versão própria do segredo**, com o JSON de uma chave só, escrita por argumento write-only e com o rótulo `<chave>-<número>`, que nunca é `AWSCURRENT`. A versão atual guarda só as chaves de fora. A referência de cada chave aponta a versão dela.

**Uma versão inicial, `{}`, ocupa o lugar de atual**, porque a primeira versão de um segredo vira a atual mesmo com rótulo próprio. Ela perde o lugar para a primeira escrita de fora.

**O número de cada chave sai de um hash da origem dela.** Ele é o gatilho da escrita e o final do rótulo.

**A réplica é só para o segredo sem chave escrita pelo Terraform.** Na prova na AWS de 27/12/2026, a réplica levou os rótulos que existiam quando foi criada e, em 30 segundos, nenhum dos escritos depois, embora a versão nova fosse legível lá pelo ID.

## Alternativas recusadas

- **Um JSON só, gravado pelo Terraform.** Apaga o que alguém escreveu por fora.
- **O mesmo JSON, relido e juntado a cada mudança.** Pede `GetSecretValue` a quem aplica e disputa com o console.
- **Um segredo por chave ou por origem.** Cada um custa US$ 0,40 por mês.
- **O valor no state.** Segurança.

## Consequências

- No máximo oito chaves escritas pelo Terraform: um segredo tem 20 rótulos, quatro têm dono, e cada chave ocupa dois enquanto é trocada.
- Quem lê pelo SDK pede a versão de cada chave, que o módulo devolve em `version_ids`.
- A chave que o Terraform escreve não aparece na página do segredo no console.
- A fórmula do número é parte da interface: mudá-la sortearia de novo todas as chaves de quem atualizar o módulo.
- Quem lê o segredo lê todas as chaves dele.
- A réplica com chaves escritas volta a ser discutida se uma prova mais longa mostrar que o rótulo só demora a chegar. Liberá-la não quebra ninguém.
