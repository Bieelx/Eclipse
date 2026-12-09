# Eclipse 0.9.0

Transfira espaços e senhas entre Macs por copiar e colar, usando um pacote criptografado com senha própria.

- **Arquivo › Transferir entre Macs…**: escolha espaços e inclua senhas e códigos de verificação, se desejar.
- No outro Mac, cole o texto, desbloqueie e confira o conteúdo antes de importar.
- Espaços existentes e senhas de contas já salvas são preservados. Importar novamente o mesmo pacote não duplica os espaços.
- Atualizador Sparkle com feed e arquivos assinados. Busca e download automáticos podem ser controlados em Configurações › Geral.
- Validação mais estrita de parâmetros TOTP e recuperação protegida de transferências interrompidas.

**Instalação inicial:** baixe o DMG e copie Eclipse para Aplicativos nos dois Macs. A versão 0.8.1 não pode atualizar sozinha porque ainda não contém o atualizador.

Os sites exigirão novo login. Cookies, passkeys, extensões, avatares, histórico, favoritos e preferências gerais não são transferidos. O cofre de senhas é global: a opção inclui todas as contas, mesmo fora dos espaços escolhidos.

Distribuição assinada com Apple Development, sem notarização. O macOS pode bloquear a primeira abertura em outro Mac. Não apague a chave `Eclipse Safe Storage` do Keychain: ela protege os dados existentes.

Verificados: builds Debug/Release, importação com sessão descartável, criptografia, recuperação, concorrência, cofre alterado/ilegível, clipboard, TOTP, traduções e assinaturas do feed e do DMG. Nenhum teste instala atualizações ou transfere dados reais.
