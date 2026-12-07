# build-wayfarer-deb

[![CI](https://github.com/jmanoel7/build-wayfarer-deb/actions/workflows/ci.yml/badge.svg)](https://github.com/jmanoel7/build-wayfarer-deb/actions/workflows/ci.yml)

Script que compila o [Wayfarer](https://codeberg.org/stronnag/wayfarer)
(gravador de tela para GNOME / Wayland / PipeWire) a partir do código-fonte
e gera um pacote `.deb` para **Debian 13 (trixie)**.

## Requisitos

- Debian 13 (trixie), amd64 ou arm64
- Usuário comum com `sudo` (usado apenas para instalar as dependências de build)
- Acesso à internet (clona o repositório do Codeberg)

## Uso

```bash
git clone https://github.com/jmanoel7/build-wayfarer-deb.git
cd build-wayfarer-deb
./build-wayfarer-deb.sh
```

O pacote é gerado em `~/deb/wayfarer-deb-build/`:

```bash
sudo apt install ~/deb/wayfarer-deb-build/wayfarer_*.deb
```

### Variáveis de ambiente

| Variável     | Padrão                     | Descrição                                     |
| ------------ | -------------------------- | --------------------------------------------- |
| `REF`        | `master`                   | Branch, tag ou commit do Wayfarer a compilar  |
| `WORKDIR`    | `~/deb/wayfarer-deb-build` | Diretório de trabalho e de saída do `.deb`    |
| `MAINTAINER` | `git config` do usuário    | Campo `Maintainer` do pacote                  |
| `SKIP_DEPS`  | `0`                        | `1` pula a instalação de dependências via apt |
| `ALLOW_ROOT` | `0`                        | `1` permite rodar como root (containers / CI) |

Exemplos:

```bash
REF=v1.3.0 ./build-wayfarer-deb.sh
WORKDIR=/tmp/wayfarer SKIP_DEPS=1 ./build-wayfarer-deb.sh
```

## O que o script faz

1. Instala as dependências de build (meson, ninja, valac, blueprint-compiler, GTK 4, GStreamer, libpulse, libportal…)
2. Clona/atualiza o repositório do Wayfarer e faz checkout de `REF`
3. Define a versão do pacote (tag limpa ou `<tag>+gitAAAAMMDD.<hash>-1`)
4. Compila com meson/ninja (`--prefix=/usr`) e instala em um `DESTDIR` temporário
5. Calcula as dependências de runtime com `dpkg-shlibdeps` e adiciona plugins do GStreamer, PipeWire e xdg-desktop-portal
6. Gera o `.deb` com `dpkg-deb`

## CI

O workflow em [`.github/workflows/ci.yml`](.github/workflows/ci.yml) roda a cada
push, pull request e semanalmente:

- **lint**: `shellcheck` e `shfmt`
- **build**: compila dentro de um container `debian:trixie`, inspeciona o pacote, instala e verifica as bibliotecas, e publica o `.deb` como artefato

## Observações

- No GNOME, é necessário o `xdg-desktop-portal-gnome`; em wlroots, o `xdg-desktop-portal-wlr`.
- O Wayfarer é licenciado sob GPL v3 ou posterior (© Jonathan Hudson). Este repositório contém apenas o script de empacotamento.

## Licença

Este repositório é licenciado sob a [GPL v3](LICENSE). O Wayfarer é licenciado sob a [GPL v3](https://codeberg.org/stronnag/wayfarer/src/branch/master/LICENCE) ou posterior (© Jonathan Hudson).
