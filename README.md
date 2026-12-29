# Bara Sesiuni

Tab-uri pentru sesiunile din aplicația Claude pe Mac (partea de Code), ca în VS Code. Bara stă peste rândul de titlu al ferestrei. Tragi un tab într-o parte și vezi două sesiuni alăturat, îl tragi înapoi și rămâne una.

![Un tab tras la dreapta deschide a doua jumătate, apoi se întoarce lângă celelalte](docs/tabs.gif)

*English: session tabs, split view by drag and drop and a file explorer for the Claude desktop app on macOS. The interface is in Romanian. To install it, give Claude this link; its steps are in [AGENTS.md](AGENTS.md).*

## Ce primești

- Un tab pentru fiecare sesiune deschisă, cu un semn când Claude lucrează sau când are un răspuns necitit.
- Jumătăți: până la cinci sesiuni una lângă alta, câte încap în fereastră. Fiecare are tab-urile ei.
- Un explorer de fișiere în stânga. Fișierele se deschid tot ca tab-uri și le poți modifica acolo.

![Explorer-ul de fișiere în stânga și un fișier deschis ca tab](docs/explorer.png)

## De ce ai nevoie

- Un Mac cu macOS 14 sau mai nou. Pe Windows nu merge.
- [Aplicația Claude](https://claude.ai/download), cu partea de Code.
- Command Line Tools de la Apple, adică uneltele cu care Mac-ul construiește aplicația din cod. Dacă lipsesc, instalarea îți deschide fereastra de unde le iei.

Am folosit bara pe un Mac cu procesor Apple și macOS 26, cu aplicația Claude 20.3155.2. Codul se compilează și pentru macOS 14 și pentru Mac-uri cu Intel, dar acolo nu am încercat-o.

## Instalare

Deschide o sesiune nouă în Code, în orice folder de pe Mac-ul tău (nu în cloud), și dă-i lui Claude linkul:

```text
Instalează-mi asta: https://github.com/IonesiCristi/bara-sesiuni
```

Claude descarcă proiectul, construiește aplicația pe Mac-ul tău și o pornește. Durează câteva minute. Poate să-ți ceară voie de câteva ori ca să ruleze comenzi, iar tu apeși Allow. Pașii lui sunt în [AGENTS.md](AGENTS.md).

### Ce faci cu mâna ta, după instalare

1. Închide aplicația Claude cu `⌘Q` și deschide-o din nou. Așa se încarcă ajutorul barei.
2. Deschide o sesiune în Code. Bara apare sus, cu o notă portocalie. Apasă pe ea, apoi pe butonul care deschide setările Mac-ului („Open System Settings”). Dacă nota nu mai e acolo, dă click dreapta pe locul gol din bară și alege „Dă voie barei…”.
3. În listă pornește „Bara Sesiuni”. Lista e la Privacy & Security → Accessibility, iar pe un Mac în română la Intimitate și securitate → Accesibilitate.

Permisiunea asta lasă bara să mute, să redimensioneze și să minimizeze fereastra Claude, să apese comenzi din meniul ei (de exemplu „Close Split View”) și să-i dea mai departe scurtăturile cu `⌘` pe care le apeși cât ești într-un fișier. macOS dă permisiunea pentru tot Mac-ul, iar bara o folosește doar pe aplicația Claude. Fără ea, o parte din mișcări nu merg.

Ca să pornească singură după ce repornești Mac-ul: click dreapta pe locul gol din bară → „Pornește odată cu Mac-ul”.

## Cum se folosește

| Vrei să… | Faci așa |
| --- | --- |
| schimbi sesiunea | click pe tab |
| deschizi o sesiune nouă | click pe simbolul Claude din capătul barei; se deschide în jumătatea în care ești |
| vezi două sesiuni alăturat | tragi un tab la marginea din dreapta sau din stânga a chatului și îi dai drumul când se luminează jumătatea |
| muți un tab în altă jumătate | îl tragi printre tab-urile ei sau în mijlocul ei |
| revii la o singură sesiune | tragi tab-ul înapoi lângă celelalte, sau click dreapta → „O singură sesiune pe ecran” |
| schimbi locul jumătăților | butoanele cu săgeți ← → |
| închizi un tab | × pe tab; sesiunea rămâne în lista din aplicația Claude |
| muți fereastra | o tragi de locul gol dintre tab-uri |
| deschizi explorer-ul | butonul din capătul stâng al barei, sau `⇧⌘E` |
| te uiți la un fișier | un click; tab-ul se schimbă la următorul fișier |
| păstrezi fișierul deschis | dublu click |
| salvezi, închizi fișierul | `⌘S`, `⌘W` |

Butoanele aplicației Claude (context, share, side panel) rămân la locul lor, la capătul jumătății în care ești.

## Când ceva nu merge

**Bara spune că macOS cere voia ta, deși comutatorul e pornit.** Se întâmplă după fiecare actualizare, fiindcă permisiunea e dată unei singure versiuni a aplicației. Apasă nota portocalie (sau click dreapta pe bară → „Dă voie barei…”) și pornește „Bara Sesiuni” din nou.

**„Claude nu lasă bara aici. Trage sesiunea din lista din stânga”.** Sesiunea în care ești a fost pornită de pe telefon sau de pe claude.ai, iar aplicația Claude nu o lasă să deschidă alte sesiuni pe Mac. E o regulă de siguranță a lor. Intră într-o sesiune pornită pe Mac și trage-o pe cealaltă lângă ea.

**Tragi un tab și nu se întâmplă nimic.** Repornește aplicația Claude, ca să se încarce ajutorul. O sesiune abia deschisă are nevoie de câteva secunde.

**Jumătatea nouă apare după o secundă, două.** Atât îi ia aplicației Claude să o construiască. Până atunci vezi un card cu numele sesiunii.

**Bara nu mai merge după ce s-a actualizat Claude.** Se poate întâmpla, fiindcă bara se sprijină pe felul în care arată și lucrează aplicația lor. Ia ultima versiune de aici sau deschide un [issue](https://github.com/IonesiCristi/bara-sesiuni/issues).

Dacă deschizi side panel-ul unei jumătăți, tab-urile lui stau sub bară. Asta nu am rezolvat încă.

## Actualizare și dezinstalare

Tot prin Claude, cu linkul:

```text
Actualizează-mi Bara Sesiuni: https://github.com/IonesiCristi/bara-sesiuni
```

```text
Dezinstalează-mi Bara Sesiuni: https://github.com/IonesiCristi/bara-sesiuni
```

După o actualizare, macOS cere din nou permisiunea. Dezinstalarea scoate aplicația, ajutorul, setările și permisiunea. Dacă ai text nesalvat într-un fișier, îl lasă pe disc și îți spune unde e.

## Ce citește și ce scrie pe Mac-ul tău

Bara nu trimite nimic pe internet. Lucrează doar cu fișiere de pe Mac-ul tău.

Citește:

- lista de sesiuni a aplicației Claude, pentru titluri și stare (`~/Library/Application Support/Claude/claude-code-sessions`);
- două valori despre lățimea jumătăților și a barei din stânga, din memoria locală a aplicației Claude (`~/Library/Application Support/Claude/Local Storage/leveldb`). Ca să le găsească, deschide fișierele de acolo, dar nu păstrează și nu scrie nimic altceva din ele;
- tema aplicației și contul în care ești (`config.json`, din același loc) și, din jurnalul ei (`~/Library/Logs/Claude/main.log`), rândul care spune ce sesiune e în față;
- numele comenzilor din meniul Claude, din fișierele aplicației, când meniul nu e în engleză;
- unde stau ferestrele pe ecran și unde apeși cu mouse-ul, ca să știe când să se miște. Nu ia titluri de ferestre, imagini sau taste din alte aplicații;
- folderul în care lucrează sesiunea și starea lui în git, când deschizi explorer-ul.

Scrie:

- `~/Library/Application Support/bara-sesiuni`: cererile către ajutor și răspunsurile lui, jurnalul barei (id-uri de sesiuni, fără titluri sau conversații) și, cât timp un fișier are modificări nesalvate, textul lui de dinainte și de acum. Folderul cu text nesalvat poate fi citit doar de contul tău;
- setările ei (`~/Library/Preferences/local.bara-sesiuni.plist`): ordinea tab-urilor, id-uri de sesiuni, căile fișierelor deschise și lățimile;
- fișierele tale, când creezi, salvezi, copiezi, redenumești, muți sau ștergi tu ceva din explorer ori dintr-un fișier deschis. Ce ștergi ajunge în coșul de gunoi.

Pornește două programe ale sistemului: `git`, pentru culorile din explorer, și `tccutil`, care îi șterge propria permisiune veche când apeși nota portocalie.

Ajutorul (`mod/`) se instalează în `~/.claude/skills/bara-sesiuni` și se încarcă în fiecare sesiune. Face trei lucruri: deschide o jumătate, închide o jumătate și citește ce sesiuni sunt pe ecran.

## Din Terminal, dacă vrei

```bash
git clone https://github.com/IonesiCristi/bara-sesiuni.git ~/code/bara-sesiuni
~/code/bara-sesiuni/install.sh
```

Actualizarea e `git pull` și din nou `./install.sh`, iar dezinstalarea e `./uninstall.sh`.

## Pentru cine vrea să schimbe codul

Poți trimite și tu fixuri sau idei. Orice pull request așteaptă aprobarea mea înainte să intre în proiect. Pașii sunt în [CONTRIBUTING.md](CONTRIBUTING.md).

Aplicația e scrisă în Swift, fără biblioteci din afară. Bara e în `Sources/`, ajutorul în `mod/`.

```bash
./try.sh 1 2 3
```

Rulează testele de trei ori, cu alte zile inventate de fiecare dată. Pentru o parte din ele: `ONLY=files`, `ONLY=keys` sau `ONLY=motion` în fața comenzii. Testele ajutorului: `claude plugin test mod`.

## Licență

[MIT](LICENSE). Proiect făcut de Cristian Ionesi pentru comunitatea Afaceri AI. Nu e făcut și nici susținut de Anthropic. Claude și simbolul lui sunt mărci ale Anthropic.

---

**Pentru Claude (sau alt agent):** pașii de instalare, actualizare și dezinstalare sunt în [`AGENTS.md`](AGENTS.md). Citește-l înainte să clonezi proiectul, fiindcă pe un Mac fără Command Line Tools începi cu altceva.
