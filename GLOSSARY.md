# tfbox

Biblioteca de módulos Terraform para AWS, com o harness que os verifica, entrega e publica.

## Linguagem

### Módulos

**Módulo**:
Um diretório sob `modules/aws/` que entrega um recurso principal da AWS e é versionado de forma independente.
_Evite_: componente, pacote

**Módulo de referência**:
A fila SQS, modelo de forma para os demais módulos.
_Evite_: template, módulo de exemplo

**Padrão de módulo**:
O documento numerado com as regras de construção de um módulo.
_Evite_: guia de estilo, convenções

### Verificação e entrega

**Harness**:
Tudo no repositório que não é módulo e existe para verificar, entregar e publicar módulos.
_Evite_: arnês, ferramental, tooling

**Gate**:
O conjunto de checks executado por um único comando. É a definição de pronto.
_Evite_: portão, pipeline, validação

**Apply real**:
A aplicação dos exemplos de um módulo na conta AWS, feita somente pela CI.
_Evite_: deploy, teste end-to-end

**Papel de teste**:
A role que a CI assume via OIDC para o apply real, confinada ao prefixo reservado aos testes.
_Evite_: role da CI, role de deploy

**Branch de trabalho**:
`feature/spec-<número>`, a branch em que uma spec é implementada e de onde sai o PR dela.
_Evite_: branch de feature, branch da spec

**Branch do harness**:
`feature/harness`, a única por onde o papel de teste muda, de uma sessão por vez.
_Evite_: branch comum, branch de infra
