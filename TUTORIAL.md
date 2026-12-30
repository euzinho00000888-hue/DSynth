# DSynth: compilar usando só o celular

1. Instale o Termux pelo F-Droid e crie uma conta no GitHub.
2. No Termux:

```sh
pkg update && pkg upgrade -y
pkg install -y git gh unzip
termux-setup-storage
cd ~ && unzip ~/storage/downloads/DSynth.zip && cd DSynth
gh auth login          # GitHub.com > HTTPS > navegador
gh auth setup-git
git config --global user.name "Seu Nome"
git config --global user.email "voce@exemplo.com"
git init -b main
git add .
git commit -m "DSynth 0.1"
gh repo create DSynth --public --source=. --push
```

3. A compilação começa sozinha no GitHub (o Android pode levar bem mais que o desktop).

```sh
gh run watch                 # acompanhar
gh run view --log-failed     # ver erros
gh run download -D ~/storage/downloads/DSynth-build
```

4. Para atualizar: `git add . && git commit -m "mudança" && git push`

No Android, instale o APK e libere o acesso a todos os arquivos quando o app pedir.
No Linux: `chmod +x DSynth && ./DSynth`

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
