# O banco e a senha dele

## Contexto

O tfbox põe uma aplicação no ar, e não guardava os dados dela. Um banco relacional tem três problemas que um módulo precisa resolver de uma vez. A senha, passada no argumento `password` do provider, fica no state. A aplicação quer uma URL, e o ECS só injeta um segredo ou uma chave dele, sem montar `postgres://…`. E a AWS não muda o motor, o usuário principal, o primeiro banco nem a criptografia de um banco, que o provider resolve recriando: num banco, isso troca os dados por nada.

## Decisão

**Instância e cluster são módulos separados, pela topologia e não pelo motor.** O `rds-instance` cobre os seis motores que o RDS roda numa instância, e o `rds-aurora`, o Aurora. O cluster de três nós do RDS fica para um módulo próprio, quando houver um caso: ele e o Aurora dividem o recurso do provider e quase nenhum argumento. No que é comum, os módulos são chamados da mesma forma.

**O módulo é dono da senha.** Ele a sorteia como valor `ephemeral` e a escreve em argumentos write-only, então ela não entra no state nem no arquivo do `plan`. Um segredo por banco a guarda, em três versões: uma vazia, que fica com os rótulos que a AWS dá à primeira versão; a da senha, gravada antes de o banco existir; e a que a aplicação lê, com os campos do banco e uma chave por URL. A senha da AWS, que ela troca a cada 7 dias, é uma opção escrita.

**Nada na chamada recria o banco.** O módulo ignora a diferença nos argumentos que a AWS não muda, e uma `postcondition` a recusa no `plan`, dizendo o que o banco tem. O nome também não muda: o `ecs-service` estende `create_before_destroy` a tudo de que depende, e um nome novo criaria um banco vazio antes de apagar o antigo. Quem quer mesmo recriar usa `terraform apply -replace`.

**Onde a AWS protege só parte, uma trava cobre o resto.** No Aurora, a proteção contra exclusão vale para o cluster, e não para os nós: quem tirasse o módulo do código perderia os nós e as regras de rede antes de o Terraform falhar no cluster. O `rds-aurora` cria um log group vazio, protegido contra exclusão, que depende de todos os outros recursos dele. Como o Terraform apaga na ordem inversa das dependências, ele é o primeiro a sair, a AWS recusa e nada mais é apagado. O `check:plans` reprova o recurso que ficar fora dela.

Como no [ADR-0007](0007-traffic-entry-split.md), os módulos nunca se chamam e só trocam strings. O `replica_of` do `rds-aurora` recebe o módulo de origem inteiro, e lê dele só os outputs que declara.

## Alternativas recusadas

- **Um só módulo para instância e cluster.** São famílias de recursos diferentes: dos argumentos da instância, muitos não existem no cluster ou têm outro nome.
- **`prevent_destroy` no lugar da trava.** Ele não aceita variável, então ninguém desligaria a proteção para apagar o banco.
- **A senha gerida pela AWS como padrão.** O segredo dela só traz usuário e senha, então não há URL, e a URL envelheceria em 7 dias. A AWS também não a aceita no primário de uma réplica nos motores comuns.
- **A senha numa variável.** Passaria pelo código, pelo state ou por quem chama.
- **Dois segredos**, um para a senha e outro para a aplicação. Custa o dobro. Fica como saída se a AWS mexer nos rótulos de um jeito que o segredo único não aguente.
- **Deixar o provider recriar.** Um `plan` lido com pressa apagaria um banco, e o restaurado nasceria diferente da chamada para sempre.

## Consequências

- Quem roda o `plan` precisa de `secretsmanager:GetSecretValue` no segredo do banco, porque o módulo relê a própria senha. `ReadOnlyAccess` não basta.
- Trocar a senha é mudar um número, e os serviços que usam `ecs_secrets` a recebem no mesmo `apply`. Uma troca que falha não se repete sozinha.
- O tfbox passa a ter o provider `random`, só para a senha `ephemeral`.
- O papel de teste passa a ler segredos, os dos testes e nenhum outro ([ADR-0002](0002-main-account-with-confined-role.md)).
- A CI não conecta em banco nenhum: a primeira conexão, a troca de senha, o upgrade, a réplica e a restauração são conferidos no primeiro uso real.
- Reabra cada ponto quando o caso dele aparecer:
  - um módulo só, se a AWS juntar instância e cluster numa família de recursos;
  - a senha gerida como padrão, se a AWS passar a entregar a URL ou a guardar os campos da conexão;
  - a recusa de recriar, se um motor passar a mudar um desses argumentos no lugar.
