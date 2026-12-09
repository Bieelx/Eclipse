# Transferência entre Macs e distribuição do Eclipse

Proposta aprovada pelo usuário em 9 de dezembro de 2026. Implementação e evidências em `../plans/2026-12-09-mac-transfer.md`.

## Objetivo

Levar a organização e as senhas do Eclipse para o MacBook novo por copiar e colar. Permitir organizar os espaços Pessoal e Hits sem apagar os espaços existentes no destino. Publicar uma versão que contenha a transferência e suporte atualizações futuras.

## Estado observado

- O app é SwiftUI/WebKit nativo. Não há necessidade de stack web.
- `Importers.swift` já exporta um espaço em `.eclipsespace`, sem senhas, e importa com novos identificadores.
- `Passwords.swift` guarda credenciais e TOTP em cofre local; `SecureStorage.swift` cifra com chave do Keychain deste Mac. Copiar esses arquivos não permite leitura em outro Mac.
- Não existe atualizador no código. GitHub possui o release `v0.8.1`; projeto local também está em 0.8.1, build 18.
- Existem alterações anteriores não commitadas em vários arquivos. Devem ser preservadas e separadas da entrega desta tarefa.

## Abordagens

1. **Texto criptografado para copiar e colar (recomendada).** Sem conta ou servidor. Reutiliza modelos de sessão e cofre; requer senha de transferência.
2. **Arquivo criptografado.** Mesmo modelo de dados, mas exige transportar um arquivo. Útil posteriormente; menos direto para o pedido atual.
3. **Sincronização contínua.** Exige serviço, identidade, resolução de conflitos e recuperação. Escopo maior que a transferência pontual solicitada.

Escolha proposta pelo agente: opção 1. Aprovada pelo usuário.

## Fluxo proposto

Em Ajustes, adicionar uma seção de transferência usando componentes nativos existentes:

```text
Transferir para outro Mac
  Espaços: [seleção dos espaços existentes]
  Incluir senhas e códigos de verificação [opcional]
  Senha de transferência / Confirmar senha
  [Copiar transferência]

Receber de outro Mac
  [campo para colar o conteúdo]
  Senha de transferência
  [Conferir conteúdo] → resumo dos espaços e total de senhas
  [Importar]
```

Exportar senhas requer autenticação local, seguindo a política existente do cofre. Senhas atualmente são globais, não pertencem a um espaço; o formulário deve explicar isso. Não inferir associação entre contas e Pessoal/Hits. Não criar ou renomear espaços automaticamente.

O pacote transporta espaços escolhidos, essenciais, pins, pastas, abas e, quando solicitado, credenciais e TOTP. Gerar novos identificadores no destino preservando referências internas. A importação adiciona espaços e mantém os existentes. Repetição deve ser reconhecida para evitar duplicação acidental. Credenciais existentes com mesma conta e site são preservadas; conflitos precisam de indicação explícita.

Cookies, sessões autenticadas, armazenamento dos sites, passkeys, extensões, fotos de avatar e preferências gerais ficam fora desta primeira entrega. A interface deve deixar o limite visível antes da cópia. Os sites podem exigir novo login.

## Proteção e integridade

Criar formato versionado com criptografia autenticada AES-GCM, sal aleatório e chave derivada da senha por API do sistema apropriada. Não exportar a chave local do Keychain. Limitar tamanho e custo de parâmetros recebidos; validar formato, versão, URLs, identificadores e referências antes de alterar o perfil. Senha errada ou conteúdo adulterado não altera dados. Não registrar conteúdo privado. Marcar a área de transferência como sensível e evitar apagar posteriormente conteúdo novo do usuário.

Gravar importação com erros propagados e cópia recuperável do estado anterior. Os métodos atuais de persistência engolem erros e precisam de um caminho que informe falhas. Preparar gravações antes de aplicar mudanças e manter registro de recuperação para restaurar os dois arquivos se houver encerramento durante a importação. Não anunciar sucesso quando persistência falhar. Usar somente dados sintéticos nos checks.

Decisões propostas pelo agente: identificar repetição pelo UUID do pacote; preservar credencial existente por site e usuário; limitar texto de entrada a 32 MiB e pastas a 16 níveis, conferindo profundidade antes de decodificar modelos recursivos. Rejeitar conteúdo fora desses limites com erro legível.

## Snapshot e release

Gerar captura da interface com sessão descartável e um instalador Release. Proposta de versão: 0.9.0, após conferir estado remoto e convenções de publicação.

Adicionar atualizador macOS mantido, com artefatos assinados e feed de releases; conferir documentação oficial antes de escolher integração. Reutilizar assinatura estável para preservar acesso ao cofre. Validar disponibilidade das chaves de assinatura antes de prometer distribuição automática.

A instalação atual não tem atualizador: publicar release não a atualiza sozinho. Será necessário instalar manualmente uma vez a versão nova no Mac do trabalho. Atualizações posteriores poderão ser verificadas e instaladas pelo app. Não substituir aplicativo em execução nesta máquina para demonstrar o recurso.

Publicação foi solicitada pelo usuário. Publicar somente artefato validado e arquivos revisados da tarefa; não incluir mudanças anteriores sem revisão.

## Verificação e conclusão

- Check executável com dados sintéticos: ida e volta, senha incorreta, adulteração, formato inválido, referências de pastas e seleção, importação repetida e conflito de credenciais.
- Validar preservação de dados existentes e falha de gravação.
- Build Debug e Release, checks de senhas e armazenamento, captura da nova tela e verificação da assinatura do pacote.
- Conferir fluxo do atualizador com feed e artefato de teste, incluindo rejeição de assinatura inválida.
- Atualizar documentação e publicar release com instrução da instalação inicial e limitações reais.

Revisão por agente independente concluída: viável; observações de persistência, recuperação, avatares e limites incorporadas. Conferência local encontrou uma identidade Apple Development válida, mas nenhuma Developer ID. Isso não comprova distribuição notarizada nem assinatura do atualizador.

Chave Ed25519 criada no Keychain e chave pública embarcada. Publicação usará assets do GitHub. Certificado Apple Development disponível; distribuição sem notarização.
