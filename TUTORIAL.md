# DSynth (Flutter): compilar usando só o celular

Baixe o `DSynth.zip` para a pasta Downloads e rode no Termux.
**Atenção:** isto apaga todos os arquivos do repositório `DSynth` (o histórico de commits continua).
Se o repositório tiver outro nome, troque no comando `gh repo clone`.

```sh
pkg update && pkg install -y git gh unzip
termux-setup-storage
gh auth login          # GitHub.com > HTTPS > navegador
gh auth setup-git
git config --global user.name "Seu Nome"
git config --global user.email "voce@exemplo.com"

cd ~ && gh repo clone DSynth dsynth-flutter && cd dsynth-flutter &&
git rm -rfq --ignore-unmatch . && git clean -fdxq &&
unzip -o ~/storage/downloads/DSynth.zip &&
git add -A && git commit -m "DSynth em Flutter" && git push -u origin HEAD
```

Se o push for recusado citando `workflow`, rode `gh auth refresh -s workflow` e depois `git push -u origin HEAD`.

```sh
gh run watch                 # acompanhar
gh run view --log-failed     # ver erros
gh run download -D ~/storage/downloads/DSynth-build
```

No Android, desinstale o DSynth antigo antes (a assinatura mudou) e libere o acesso a todos os arquivos.
No Linux: `chmod +x dsynth && ./dsynth` (mantenha a pasta inteira junto).

## Criar um cantor

    MeuCantor/
      informations.xml
      icon.png
      amostras/   (a.wav, ka.mp3, ... o nome do arquivo é a letra da nota)

informations.xml:

```xml
<voice>
  <name>Meu Cantor</name>
  <icon>icon.png</icon>
  <folder>amostras</folder>
</voice>
```

Compacte a pasta em .zip e use **Importar voz**. Letras sem amostra usam o robô interno.
