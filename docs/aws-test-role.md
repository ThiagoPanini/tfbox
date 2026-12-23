# Papel de teste na AWS

A CI do tfbox prova os módulos com apply real usando o papel `tfbox-ci-test-role`, assumido por OIDC. Ele está definido em [`infra/test-role/template.yaml`](../infra/test-role/template.yaml) e é aplicado pelo mantenedor com [`infra/test-role/apply.sh`](../infra/test-role/apply.sh). Nenhum agente aplica nada na AWS.

## Aplicar

No CloudShell da conta, com um usuário que administre IAM e CloudFormation:

```bash
curl -fsSL https://raw.githubusercontent.com/ThiagoPanini/tfbox/feature/improving-modules/infra/test-role/apply.sh | bash
```

O roteiro cria a stack `tfbox-ci-test-role` em `sa-east-1`, reaproveita o provedor OIDC do GitHub se a conta já tiver um e termina mostrando o ARN do papel e o comando `gh secret set` que o grava como `AWS_TEST_ROLE_ARN` no environment `aws-test`. Rode esse comando num terminal fora da sessão do agente, para o ARN não entrar na conversa.

## Reaplicar

Reaplique quando um PR mudar `infra/test-role/`, o que acontece quando um módulo exige um serviço ou uma permissão nova.

O roteiro vem de uma branch em que agentes escrevem e roda com as suas credenciais de administrador. Por isso, leia antes e aplique exatamente o commit que leu:

1. Leia as mudanças de `infra/test-role/` em [`main...feature/improving-modules`](https://github.com/ThiagoPanini/tfbox/compare/main...feature/improving-modules).
2. Rode no CloudShell, trocando `<sha>` pelo commit lido:

```bash
sha=<sha>; curl -fsSL https://raw.githubusercontent.com/ThiagoPanini/tfbox/$sha/infra/test-role/apply.sh | REF=$sha bash
```

Rodar de novo sem mudança não altera nada.

## Pedir uma permissão nova

Se a CI falhar com `AccessDenied`, a correção é no template, nunca no teste. Para um serviço novo:

- acrescente `<serviço>:*` e o ARN com o prefixo `tfbox-test-` à declaração `TestResources`;
- acrescente à declaração `List` a ação de listagem de que a limpeza precisa;
- acrescente à declaração `DenyDataAccessInvocationAndNewKeys` as ações que leem dados ou executam código.

A política tem o limite de 6144 caracteres do IAM, sem contar espaços.

## O que o papel pode e não pode

- Age só sobre recursos `tfbox-test-*`, só em `sa-east-1` (o IAM é global), nos serviços SQS, SNS, DynamoDB, Lambda, CloudWatch Logs, EventBridge e IAM.
- Não lê mensagens, itens de tabela nem eventos de log. Não invoca função. Não cria chave KMS.
- Toda role que ele cria leva o permissions boundary `tfbox-ci-test-boundary`, que ele não consegue remover. Só passa roles de teste, e só ao Lambda.
- Não altera a si mesmo, a própria política nem o boundary.
- Só é assumido por este repositório, pelo environment `aws-test`, que só aceita a branch `feature/improving-modules`.

## Limites conhecidos

- Listagens não aceitam restrição por prefixo, e a limpeza depende delas. O papel enxerga metadados de toda a conta. Em particular, `lambda:ListFunctions` devolve **as variáveis de ambiente de todas as funções Lambda de `sa-east-1`**: não guarde segredos nelas.
- Não crie nada à mão com o prefixo `tfbox-test-`. O papel trata esses recursos como seus, e a limpeza os apaga.
