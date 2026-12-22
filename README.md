# L'Imposteur

Jeu de soirée sur téléphones, à partir de 3 joueurs. GitHub Pages + Supabase.

## Mise en route (une seule fois)
1. Créer un projet sur https://supabase.com
2. Authentication > Sign In / Providers : activer **Anonymous sign-ins**
3. SQL Editor : coller `supabase.sql` puis **Run**
4. Dans `index.html`, remplir `SUPABASE_URL` et `SUPABASE_KEY` (clé *publishable*, jamais la clé secrète)

## Règles
- Tous reçoivent le même mot secret, sauf l'imposteur qui ne voit que la catégorie.
- Chacun donne à voix haute un mot indice, puis tout le monde vote.
- Égalité : on revote.
- Imposteur démasqué : il gagne s'il devine le mot, sinon les innocents gagnent.
- L'imposteur gagne aussi s'il ne reste que 2 joueurs.
