# Otimizador de Rotas — Android

Aplicativo Flutter inicial para importar planilhas XLSX exportadas pelo app de entregador, agrupar entregas no mesmo ponto e sugerir uma sequência de visitas iniciando pela localização GPS atual.

## Estado da versão 0.1
- Importação de `.xlsx` com colunas `SPX TN`, `Destination Address`, `Bairro`, `City`, `Latitude`, `Longitude`, `Sequence` e `Stop`.
- Agrupamento por coordenadas e endereço (não usa o número Stop sozinho, pois ele pode se repetir em endereços diferentes).
- GPS atual como origem.
- Heurística inicial de vizinho mais próximo usando distância em linha reta.
- Mapa OpenStreetMap e abertura de navegação externa.
- Perfis: PASSEIO, MOTO, VAN, FIORINO, UTILITÁRIO e INDEPENDENTE.

## Limitação importante
A sequência desta primeira versão é uma **pré-otimização geométrica**, não uma otimização viária completa. Ela não considera ainda mão única, conversões proibidas, trânsito, restrições específicas por veículo, tempo de serviço ou capacidade. A próxima evolução deve usar um serviço de roteamento viário (por exemplo, OSRM/GraphHopper ou backend próprio) e comparar distância/tempo reais. O perfil INDEPENDENTE significa que o algoritmo não aplica restrição por tipo de veículo; não significa que o veículo seja irrelevante para regras de trânsito.

## Gerar APK pelo GitHub
1. Crie um repositório no GitHub.
2. Envie todos os arquivos desta pasta para a branch `main`.
3. Abra **Actions** e execute **Build Android APK** (ou faça um push).
4. Ao terminar, abra a execução e baixe o artefato `otimizador-rotas-apk`.
5. Extraia o arquivo `app-release.apk` e instale no Android.

O GitHub Actions gera o APK; não é necessário ter Android Studio instalado localmente.

## Permissões
O app solicita localização em primeiro plano somente quando o usuário toca em **Usar GPS atual**. A localização não é enviada para servidor nesta versão.

## Planilha de entrada
A primeira aba deve conter cabeçalhos compatíveis com o arquivo de exemplo:
- `SPX TN`
- `Destination Address`
- `Bairro`
- `City`
- `Latitude`
- `Longitude`

Cabeçalhos adicionais `Sequence` e `Stop` são opcionais. Linhas sem coordenadas válidas são ignoradas e contabilizadas no aviso.
