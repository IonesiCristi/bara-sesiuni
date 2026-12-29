# Vrei să ajuți?

Poți raporta o problemă, propune o idee sau trimite o schimbare în cod. Orice schimbare trece pe la mine: o citesc, o încerc și o aprob înainte să intre în proiect.

## O problemă sau o idee

Deschide un [issue](https://github.com/IonesiCristi/bara-sesiuni/issues/new/choose). Un issue e un mesaj public, deci nu pune în el titluri de sesiuni, conversații sau chei.

## O schimbare în cod, cu Claude

Ai nevoie de un cont de GitHub. Într-o sesiune din Code scrii ce vrei să repari, cu linkul proiectului:

```text
Vreau să repar ceva în https://github.com/IonesiCristi/bara-sesiuni și să trimit un pull request.
Problema: când trag un tab în stânga, …
```

Claude își face o copie a proiectului pe contul tău, schimbă codul, rulează testele și îți arată ce urmează să trimită. Pull request-ul e propunerea ta: eu o văd, pot lăsa comentarii și o adaug când e gata.

## O schimbare în cod, de mână

1. Fă un fork și o ramură nouă.
2. Schimbă codul. `Sources/` e bara, `mod/` e ajutorul din sesiuni. Harta fișierelor e în [AGENTS.md](AGENTS.md).
3. Rulează `./try.sh 1 2 3`, apoi `./install.sh` și încearcă bara pe Mac-ul tău.
4. Deschide pull request-ul și scrie ce ai schimbat și cum ai încercat.

## Ce mă uit să fie

- O singură schimbare într-un pull request. Dacă ai două, trimite două.
- Un test nou pentru ce ai reparat, dacă se poate.
- Bara nu trimite nimic pe internet și nu scrie în fișierele aplicației Claude.
- Fără biblioteci din afară.
- Nimic care ocolește întrebările sau regulile de siguranță din macOS ori din aplicația Claude.

Ce trimiți intră sub aceeași [licență MIT](LICENSE).
