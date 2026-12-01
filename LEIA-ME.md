# SabClip iOS 1.0 — projeto nativo (iOS 16+)

Não é um PWA: SwiftUI, AVKit, Photos, armazenamento local e compartilhamento do iOS. O endereço do servidor é digitado no aparelho; nenhum endereço privado, clipe ou credencial é incluído no código. O servidor web continua disponível no mesmo endereço. A primeira compilação para iOS ainda precisa ser feita no GitHub (não há Xcode neste ambiente). A logo oficial da Sabrina com bolo de cerejas está integrada no ícone iOS (PNG RGB 1024×1024 com fundo roxo escuro) e na interface (PNG transparente).

## 1. Atualizar a API no CachyOS
Com o ZIP extraído, execute na pasta SabClip-iOS:

```bash
bash servidor/atualizar.sh
```

O script preserva a configuração da pasta de clipes, o serviço Tailscale e o site. Faz backup do servidor anterior e restaura se o teste da API falhar. Não precisa de sudo.

## 2. Compilar gratuitamente
A compilação padrão do GitHub Actions é gratuita em repositórios públicos; o código ficará público. Não publique vídeos, endereços privados ou credenciais. No terminal, dentro da pasta SabClip-iOS:

```bash
sudo pacman -S --needed git github-cli
gh auth login
git init -b main
git add .
git commit -m 'SabClip iOS 1.0'
gh repo create sabclip-ios --public --source=. --remote=origin --push
```

Se Git pedir nome/e-mail, configure `git config user.name` e `git config user.email` com seus próprios valores (pode usar o e-mail noreply do GitHub). No login do gh escolha GitHub.com, HTTPS e navegador. O comando final cria um repositório **público**. Se já existir, escolha outro nome. Use conta gratuita; não adicione runners pagos. Se preferir código privado, não use `--public` e verifique a franquia de minutos antes de compilar.

Abra o repositório > Actions > Gerar SabClip IPA. Abra a execução mais recente e baixe o artifact `SabClip-iOS`, extraindo `SabClip.ipa`. Se não rodar automaticamente, clique Run workflow. Alternativamente, depois de uma execução bem-sucedida, `gh run download -n SabClip-iOS` baixa o arquivo.

## 3. Instalar no iPhone
Siga https://docs.sidestore.io/docs/installation/prerequisites.html e https://docs.sidestore.io/docs/installation/install.html para instalar SideStore pelo iLoader no Linux com cabo USB, conta Apple gratuita e Developer Mode quando solicitado. Depois importe o arquivo SabClip.ipa pelo botão + em My Apps do SideStore. A assinatura gratuita vence a cada 7 dias e requer renovação. Use a VPN indicada no guia do SideStore durante assinatura/renovação; depois volte ao Tailscale para abrir o SabClip. Não compartilhe senha, códigos de autenticação nem arquivo de pareamento com terceiros.

## 4. Conectar
Abra SabClip > Ajustes e cole o mesmo endereço HTTPS `.ts.net` que já funciona no Safari. Toque Salvar e conectar. A biblioteca atualiza a cada 20 segundos enquanto o app está aberto e também ao puxar para baixo. Em Baixados ficam cópias locais. O menu de cada clipe permite salvar em Fotos (formatos compatíveis) ou compartilhar. Vídeos MKV/WebM/AVI podem não reproduzir ou ser aceitos por Fotos; o download original continua possível. O bloqueio opcional por Face ID/código é local e não substitui as permissões do Tailscale. Não há notificações push nem sincronização em segundo plano nesta versão.

## Verificação e limitações
O servidor usa os mesmos endpoints existentes `/media`, `/download` e `/thumb` e adiciona `/api/v1/clips`. O app nunca exclui o arquivo no computador. A execução local do backend e a análise sintática Swift foram verificadas; compilação, assinatura e teste em aparelho real ainda pendentes. Se o build falhar, abra o log de Actions e envie o erro.
