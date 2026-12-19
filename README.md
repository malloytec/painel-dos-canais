# Painel dos Canais

Painel de estúdio para organizar vários canais do YouTube: produção de cada canal, storyboard das histórias e uma biblioteca de personagens, animais, objetos e animações do Blender.

## O que tem

- **Visão geral**: um monitor e um celular com cenas animadas (feitas em código), o nome dos canais em produção trocando a cada 10 segundos e os vídeos que podem sair hoje.
- **Canais**: grade com todos os canais. Cada canal tem:
  - **Fluxo**: cards conectados (Referências → Ideias → Roteiro → Blender → Edição → Publicados), com imagens, caixas de link e notas pelo botão direito. Clicar num card abre o modal de opções.
  - **Storyboard**: histórias do canal, cena por cena, com imagem, plano e duração.
- **Biblioteca**: personagens (protagonistas e NPCs), animais, objetos e animações, com foto, arquivo `.blend` e fonte.
- **Aparência**: 9 temas prontos e um personalizado.

## Como abrir

É um arquivo só. Basta abrir o `index.html` no navegador, ou publicar a pasta em qualquer hospedagem de sites estáticos (GitHub Pages, Netlify, Vercel).

Precisa de internet na primeira abertura para carregar o React e o React Flow pelo CDN `unpkg.com` e as fontes do Google Fonts.

## Onde ficam os dados

Tudo o que você cadastra (canais, vídeos, histórias, imagens, tema escolhido) fica salvo **no navegador de quem usa** (`localStorage`). Cada pessoa e cada aparelho têm os seus próprios dados, e nada é enviado para um servidor.

As imagens são reduzidas para no máximo 900 px antes de salvar, mas o navegador tem um limite de espaço (normalmente 5 MB). Se ele encher, o painel mostra um aviso.

## Tecnologia

- React 18 e React Flow 11 (via CDN, sem etapa de build)
- Animações em Canvas 2D, que pausam quando saem da tela ou quando a aba fica em segundo plano
- Respeita a opção do sistema de reduzir animações
