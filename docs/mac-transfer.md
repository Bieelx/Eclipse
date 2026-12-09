# Transferir o Eclipse para outro Mac

Disponível a partir do Eclipse 0.9.0, em **Arquivo › Transferir entre Macs…** ou **Configurações › Transferir entre Macs**.

1. Instale o Eclipse 0.9.0 nos dois Macs.
2. No Mac de origem, escolha os espaços desejados, por exemplo Pessoal e Hits.
3. Para levar as senhas, marque **Incluir senhas e códigos de verificação** e autorize com Touch ID ou a senha do Mac. O cofre é global: inclui todas as contas, mesmo fora dos espaços escolhidos.
4. Defina e confirme uma senha de transferência com pelo menos 12 caracteres. Clique em **Copiar transferência criptografada**.
5. Leve o texto copiado ao outro Mac. Em **Receber de outro Mac**, cole o texto e digite a senha de transferência.
6. Clique em **Conferir transferência**, revise nomes e quantidade de senhas e confirme a importação.

Os espaços existentes são mantidos. Contas com o mesmo site e usuário no destino também são mantidas, inclusive quando a senha recebida é diferente. O Eclipse informa quantas contas foram preservadas. Reutilizar exatamente o mesmo pacote não duplica a importação; uma nova exportação é um pacote novo.

São transferidos espaços, essenciais, abas fixadas, pastas, abas da web e, opcionalmente, senhas e códigos TOTP. Os sites exigirão novo login. Cookies, sessões autenticadas, armazenamento de sites, passkeys, extensões, fotos de avatar, favoritos, histórico e preferências gerais não são incluídos. Abas locais ou com esquemas diferentes de HTTP/HTTPS e `about:blank` impedem a exportação desta primeira versão.

O texto é cifrado com AES-256-GCM e uma chave derivada da senha com PBKDF2-HMAC-SHA256, 600.000 iterações e sal aleatório. A chave local do Keychain não é exportada. Guarde a senha de transferência separadamente; sem ela o pacote não pode ser recuperado. A importação admite até 32 MiB de texto, 100 espaços, 100.000 objetos e 16 níveis de pastas.

O cofre local precisa estar legível e permanecer consistente com o arquivo em disco. Se outro processo alterar esse arquivo, o Eclipse interrompe a transferência. Reinicie para carregar o estado atual antes de tentar novamente. Não execute duas cópias normais do Eclipse simultaneamente.

## Atualizações

O Eclipse 0.8.1 e versões anteriores não têm atualizador. Instale a 0.9.0 manualmente uma vez, copiando o app do DMG para Aplicativos. O perfil continua no diretório de dados do Eclipse. Não apague a chave `Eclipse Safe Storage` para resolver um pedido de acesso: ela protege o perfil existente.

A partir da 0.9.0, **Eclipse › Buscar atualizações…** verifica releases com Sparkle. Em Configurações › Geral, controle a busca e o download automáticos. A instalação segue o fluxo do Sparkle, inclusive autorização e reinício quando necessários. Arquivos de atualização e feed têm assinatura Ed25519; uma assinatura inválida impede o uso do artefato.

Esta distribuição usa o certificado Apple Development disponível e não é notarizada. O Gatekeeper pode bloquear a primeira abertura em outro Mac. Essa condição não equivale a uma distribuição Developer ID aprovada. Uma mudança desde uma assinatura ad hoc também pode exigir autorizar novamente o acesso ao Keychain.

A chave privada de atualização fica no Keychain da máquina de desenvolvimento, na conta Sparkle `local.browser.Browser`. Ela não faz parte da transferência do perfil nem do repositório. Preserve-a para assinar os próximos releases.

## Verificação

```sh
./scripts/check-transfer.sh
./scripts/check-passwords.sh
./scripts/check-secure-storage.sh
./scripts/check-zen.sh
./scripts/build.sh
./scripts/check-transfer-app.sh
bash scripts/check-language.sh
./scripts/release.sh 0.9.0
./scripts/check-updater.sh dist/release-0.9.0
```

Os checks de integração usam sessões descartáveis, cofre sintético, clipboard exclusivo de teste e host com identificador temporário para o atualizador. Não instalam atualizações. O teste de uma atualização instalada entre dois Macs e a autorização biométrica com contas reais permanecem manuais.
