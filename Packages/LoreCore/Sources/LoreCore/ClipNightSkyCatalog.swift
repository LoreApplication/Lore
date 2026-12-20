// Launch 1.1: #368's star catalog for the App Clip's sky (`NightSky.catalog`), moved here from
// NightSkyCatalog.swift, which #367 also adds for its own sky (`NightSkyCatalog`).
// Generated from the mockup star catalog (invite-clip/tools/catalog.js). Hand-authored for Lore from
// public-domain data: J2000 RA (hours) and Dec (degrees) as in the Yale Bright Star Catalogue (5th ed.) /
// Hipparcos, rounded to 4 places; V magnitudes rounded to 2. Tint: b blue-white, w white, y yellow, o orange, r red.
// About 150 of the brightest stars that rise over New York, plus the stars of 23 well-known figures.

extension NightSky {
    /// (RA hours, Dec degrees, V magnitude, tint), in catalog order.
    public static let catalog: [Star] = [
        Star(ra: 5.9195, dec: 7.4071, mag: 0.5, tint: .r), // Betelgeuse
        Star(ra: 5.2423, dec: -8.2016, mag: 0.13, tint: .b), // Rigel
        Star(ra: 5.4188, dec: 6.3497, mag: 1.64, tint: .b), // Bellatrix
        Star(ra: 5.7959, dec: -9.6696, mag: 2.06, tint: .b), // Saiph
        Star(ra: 5.6793, dec: -1.9426, mag: 1.77, tint: .b), // Alnitak
        Star(ra: 5.6036, dec: -1.2019, mag: 1.69, tint: .b), // Alnilam
        Star(ra: 5.5334, dec: -0.2991, mag: 2.23, tint: .b), // Mintaka
        Star(ra: 5.5856, dec: 9.9342, mag: 3.39, tint: .b), // Meissa
        Star(ra: 5.5903, dec: -5.9099, mag: 2.77, tint: .b), // Hatysa
        Star(ra: 4.5987, dec: 16.5093, mag: 0.87, tint: .o), // Aldebaran
        Star(ra: 5.4382, dec: 28.6075, mag: 1.65, tint: .b), // Elnath
        Star(ra: 5.6274, dec: 21.1426, mag: 3, tint: .b), // Tianguan
        Star(ra: 4.3299, dec: 15.6276, mag: 3.65, tint: .o), // Prima Hyadum
        Star(ra: 4.3823, dec: 17.5425, mag: 3.76, tint: .o),
        Star(ra: 4.4769, dec: 19.1804, mag: 3.53, tint: .o), // Ain
        Star(ra: 4.4782, dec: 15.8709, mag: 3.4, tint: .w),
        Star(ra: 3.7914, dec: 24.1051, mag: 2.87, tint: .b), // Alcyone
        Star(ra: 3.8193, dec: 24.0534, mag: 3.62, tint: .b), // Atlas
        Star(ra: 3.7479, dec: 24.1133, mag: 3.7, tint: .b), // Electra
        Star(ra: 3.7636, dec: 24.3678, mag: 3.87, tint: .b), // Maia
        Star(ra: 3.7721, dec: 23.9484, mag: 4.18, tint: .b), // Merope
        Star(ra: 3.7535, dec: 24.4672, mag: 4.29, tint: .b), // Taygeta
        Star(ra: 7.5767, dec: 31.8883, mag: 1.58, tint: .w), // Castor
        Star(ra: 7.7553, dec: 28.0262, mag: 1.14, tint: .o), // Pollux
        Star(ra: 6.6285, dec: 16.3993, mag: 1.93, tint: .w), // Alhena
        Star(ra: 6.7322, dec: 25.1311, mag: 2.98, tint: .y), // Mebsuta
        Star(ra: 6.3826, dec: 22.5136, mag: 2.87, tint: .r), // Tejat
        Star(ra: 7.3354, dec: 21.9823, mag: 3.53, tint: .w), // Wasat
        Star(ra: 6.248, dec: 22.5068, mag: 3.28, tint: .r), // Propus
        Star(ra: 5.2782, dec: 45.998, mag: 0.08, tint: .y), // Capella
        Star(ra: 5.9921, dec: 44.9474, mag: 1.9, tint: .w), // Menkalinan
        Star(ra: 5.9954, dec: 37.2126, mag: 2.62, tint: .w), // Mahasim
        Star(ra: 4.9499, dec: 33.1661, mag: 2.69, tint: .o), // Hassaleh
        Star(ra: 5.0328, dec: 43.8233, mag: 2.99, tint: .w), // Almaaz
        Star(ra: 6.7525, dec: -16.7161, mag: -1.46, tint: .w), // Sirius
        Star(ra: 6.3783, dec: -17.9559, mag: 1.98, tint: .b), // Mirzam
        Star(ra: 6.9771, dec: -28.9721, mag: 1.5, tint: .b), // Adhara
        Star(ra: 7.1399, dec: -26.3932, mag: 1.84, tint: .y), // Wezen
        Star(ra: 7.4016, dec: -29.3031, mag: 2.45, tint: .b), // Aludra
        Star(ra: 6.3385, dec: -30.0634, mag: 3.02, tint: .b), // Furud
        Star(ra: 7.655, dec: 5.225, mag: 0.34, tint: .w), // Procyon
        Star(ra: 7.4525, dec: 8.2893, mag: 2.89, tint: .b), // Gomeisa
        Star(ra: 10.1395, dec: 11.9672, mag: 1.36, tint: .b), // Regulus
        Star(ra: 11.8177, dec: 14.5721, mag: 2.14, tint: .w), // Denebola
        Star(ra: 10.3329, dec: 19.8415, mag: 2.01, tint: .o), // Algieba
        Star(ra: 11.2351, dec: 20.5237, mag: 2.56, tint: .w), // Zosma
        Star(ra: 11.2373, dec: 15.4296, mag: 3.33, tint: .w), // Chertan
        Star(ra: 10.1222, dec: 16.7627, mag: 3.48, tint: .w),
        Star(ra: 9.7641, dec: 23.7743, mag: 2.98, tint: .y),
        Star(ra: 9.8794, dec: 26.007, mag: 3.88, tint: .o), // Rasalas
        Star(ra: 10.2782, dec: 23.4173, mag: 3.44, tint: .w), // Adhafera
        Star(ra: 11.0621, dec: 61.751, mag: 1.79, tint: .o), // Dubhe
        Star(ra: 11.0307, dec: 56.3824, mag: 2.37, tint: .w), // Merak
        Star(ra: 11.8972, dec: 53.6948, mag: 2.44, tint: .w), // Phecda
        Star(ra: 12.2571, dec: 57.0326, mag: 3.31, tint: .w), // Megrez
        Star(ra: 12.9005, dec: 55.9598, mag: 1.77, tint: .w), // Alioth
        Star(ra: 13.3988, dec: 54.9254, mag: 2.27, tint: .w), // Mizar
        Star(ra: 13.7923, dec: 49.3133, mag: 1.86, tint: .b), // Alkaid
        Star(ra: 2.5303, dec: 89.2641, mag: 1.98, tint: .y), // Polaris
        Star(ra: 14.8451, dec: 74.1555, mag: 2.08, tint: .o), // Kochab
        Star(ra: 15.3455, dec: 71.834, mag: 3.05, tint: .w), // Pherkad
        Star(ra: 17.5369, dec: 86.5865, mag: 4.35, tint: .w), // Yildun
        Star(ra: 16.7662, dec: 82.0373, mag: 4.21, tint: .y),
        Star(ra: 15.7343, dec: 77.7945, mag: 4.29, tint: .w),
        Star(ra: 16.2918, dec: 75.7553, mag: 4.95, tint: .w),
        Star(ra: 0.153, dec: 59.1498, mag: 2.28, tint: .w), // Caph
        Star(ra: 0.6751, dec: 56.5373, mag: 2.24, tint: .o), // Schedar
        Star(ra: 0.9451, dec: 60.7167, mag: 2.15, tint: .b), // Navi
        Star(ra: 1.4303, dec: 60.2353, mag: 2.66, tint: .w), // Ruchbah
        Star(ra: 1.9066, dec: 63.6701, mag: 3.35, tint: .b), // Segin
        Star(ra: 21.3097, dec: 62.5856, mag: 2.45, tint: .w), // Alderamin
        Star(ra: 21.4777, dec: 70.5607, mag: 3.23, tint: .b), // Alfirk
        Star(ra: 23.6558, dec: 77.6323, mag: 3.21, tint: .o), // Errai
        Star(ra: 22.828, dec: 66.2004, mag: 3.52, tint: .o),
        Star(ra: 22.1809, dec: 58.2013, mag: 3.35, tint: .o),
        Star(ra: 3.4054, dec: 49.8612, mag: 1.79, tint: .y), // Mirfak
        Star(ra: 3.1361, dec: 40.9556, mag: 2.12, tint: .b), // Algol
        Star(ra: 3.0799, dec: 53.5064, mag: 2.93, tint: .y),
        Star(ra: 3.7154, dec: 47.7876, mag: 3.01, tint: .b),
        Star(ra: 3.9642, dec: 40.0102, mag: 2.89, tint: .b),
        Star(ra: 3.9022, dec: 31.8836, mag: 2.85, tint: .b),
        Star(ra: 2.845, dec: 55.8955, mag: 3.76, tint: .o), // Miram
        Star(ra: 0.1398, dec: 29.0904, mag: 2.06, tint: .b), // Alpheratz
        Star(ra: 0.6555, dec: 30.8612, mag: 3.27, tint: .o),
        Star(ra: 1.1622, dec: 35.6206, mag: 2.05, tint: .r), // Mirach
        Star(ra: 2.065, dec: 42.3297, mag: 2.1, tint: .o), // Almach
        Star(ra: 23.0793, dec: 15.2053, mag: 2.48, tint: .b), // Markab
        Star(ra: 23.0629, dec: 28.0828, mag: 2.42, tint: .r), // Scheat
        Star(ra: 0.2206, dec: 15.1836, mag: 2.83, tint: .b), // Algenib
        Star(ra: 21.7364, dec: 9.875, mag: 2.38, tint: .o), // Enif
        Star(ra: 22.691, dec: 10.8314, mag: 3.4, tint: .b), // Homam
        Star(ra: 22.17, dec: 6.1979, mag: 3.53, tint: .w), // Biham
        Star(ra: 22.7167, dec: 30.2212, mag: 2.94, tint: .y), // Matar
        Star(ra: 20.6905, dec: 45.2803, mag: 1.25, tint: .w), // Deneb
        Star(ra: 20.3705, dec: 40.2567, mag: 2.23, tint: .y), // Sadr
        Star(ra: 20.7702, dec: 33.9703, mag: 2.48, tint: .o), // Aljanah
        Star(ra: 19.7496, dec: 45.1308, mag: 2.87, tint: .b), // Fawaris
        Star(ra: 19.512, dec: 27.9597, mag: 3.05, tint: .o), // Albireo
        Star(ra: 21.2156, dec: 30.2269, mag: 3.21, tint: .y),
        Star(ra: 18.6156, dec: 38.7837, mag: 0.03, tint: .b), // Vega
        Star(ra: 18.8347, dec: 33.3627, mag: 3.52, tint: .b), // Sheliak
        Star(ra: 18.9824, dec: 32.6896, mag: 3.25, tint: .b), // Sulafat
        Star(ra: 18.7462, dec: 37.6051, mag: 4.34, tint: .w),
        Star(ra: 18.9084, dec: 36.8986, mag: 4.22, tint: .r),
        Star(ra: 19.8464, dec: 8.8683, mag: 0.76, tint: .w), // Altair
        Star(ra: 19.771, dec: 10.6133, mag: 2.72, tint: .o), // Tarazed
        Star(ra: 19.9219, dec: 6.4068, mag: 3.71, tint: .y), // Alshain
        Star(ra: 19.4249, dec: 3.1148, mag: 3.36, tint: .w),
        Star(ra: 19.0902, dec: 13.8635, mag: 2.99, tint: .w), // Okab
        Star(ra: 20.1884, dec: -0.8215, mag: 3.23, tint: .b),
        Star(ra: 19.1041, dec: -4.8826, mag: 3.43, tint: .b),
        Star(ra: 16.4901, dec: -26.432, mag: 0.96, tint: .r), // Antares
        Star(ra: 16.0906, dec: -19.8055, mag: 2.62, tint: .b), // Acrab
        Star(ra: 16.0056, dec: -22.6217, mag: 2.29, tint: .b), // Dschubba
        Star(ra: 15.9809, dec: -26.1141, mag: 2.89, tint: .b), // Fang
        Star(ra: 16.3531, dec: -25.5928, mag: 2.89, tint: .b), // Alniyat
        Star(ra: 16.5981, dec: -28.216, mag: 2.82, tint: .b), // Paikauhale
        Star(ra: 16.8361, dec: -34.2932, mag: 2.29, tint: .o), // Larawag
        Star(ra: 16.8645, dec: -38.0474, mag: 3, tint: .b), // Xamidimura
        Star(ra: 16.9097, dec: -42.3614, mag: 3.62, tint: .o),
        Star(ra: 17.2025, dec: -43.2392, mag: 3.33, tint: .w),
        Star(ra: 17.622, dec: -42.9978, mag: 1.86, tint: .w), // Sargas
        Star(ra: 17.793, dec: -40.127, mag: 2.99, tint: .y),
        Star(ra: 17.7081, dec: -39.03, mag: 2.39, tint: .b), // Girtab
        Star(ra: 17.5601, dec: -37.1038, mag: 1.62, tint: .b), // Shaula
        Star(ra: 17.5127, dec: -37.2958, mag: 2.7, tint: .b), // Lesath
        Star(ra: 18.4029, dec: -34.3846, mag: 1.85, tint: .b), // Kaus Australis
        Star(ra: 18.3499, dec: -29.8281, mag: 2.7, tint: .o), // Kaus Media
        Star(ra: 18.4662, dec: -25.4217, mag: 2.81, tint: .o), // Kaus Borealis
        Star(ra: 18.9211, dec: -26.2967, mag: 2.05, tint: .b), // Nunki
        Star(ra: 19.0435, dec: -29.8801, mag: 2.6, tint: .w), // Ascella
        Star(ra: 18.7609, dec: -26.9908, mag: 3.17, tint: .b),
        Star(ra: 19.1157, dec: -27.6704, mag: 3.32, tint: .o),
        Star(ra: 18.0968, dec: -30.4241, mag: 2.99, tint: .o), // Alnasl
        Star(ra: 14.261, dec: 19.1824, mag: -0.05, tint: .o), // Arcturus
        Star(ra: 14.7498, dec: 27.0742, mag: 2.37, tint: .o), // Izar
        Star(ra: 15.2584, dec: 33.3148, mag: 3.47, tint: .y),
        Star(ra: 15.0324, dec: 40.3906, mag: 3.49, tint: .y), // Nekkar
        Star(ra: 14.5347, dec: 38.3083, mag: 3.04, tint: .w), // Seginus
        Star(ra: 14.5306, dec: 30.3714, mag: 3.57, tint: .o),
        Star(ra: 13.9114, dec: 18.3977, mag: 2.68, tint: .y), // Muphrid
        Star(ra: 15.5781, dec: 26.7147, mag: 2.23, tint: .w), // Alphecca
        Star(ra: 15.4638, dec: 29.1057, mag: 3.68, tint: .w),
        Star(ra: 15.5488, dec: 31.3591, mag: 4.14, tint: .b),
        Star(ra: 15.7126, dec: 26.2956, mag: 3.81, tint: .w),
        Star(ra: 15.8259, dec: 26.0684, mag: 4.63, tint: .y),
        Star(ra: 15.9598, dec: 26.8779, mag: 4.15, tint: .o),
        Star(ra: 16.6881, dec: 31.6027, mag: 2.81, tint: .y),
        Star(ra: 16.7149, dec: 38.9223, mag: 3.48, tint: .y),
        Star(ra: 17.2508, dec: 36.8092, mag: 3.16, tint: .o),
        Star(ra: 17.0047, dec: 30.9264, mag: 3.92, tint: .w),
        Star(ra: 16.5037, dec: 21.4896, mag: 2.78, tint: .y), // Kornephoros
        Star(ra: 17.2441, dec: 14.3903, mag: 3.08, tint: .r), // Rasalgethi
        Star(ra: 17.2505, dec: 24.8392, mag: 3.14, tint: .w), // Sarin
        Star(ra: 13.4199, dec: -11.1613, mag: 0.97, tint: .b), // Spica
        Star(ra: 12.6943, dec: -1.4494, mag: 2.74, tint: .w), // Porrima
        Star(ra: 13.0363, dec: 10.9591, mag: 2.79, tint: .y), // Vindemiatrix
        Star(ra: 12.9267, dec: 3.3975, mag: 3.39, tint: .r), // Minelauva
        Star(ra: 11.8449, dec: 1.7647, mag: 3.59, tint: .y), // Zavijava
        Star(ra: 12.3318, dec: -0.6668, mag: 3.89, tint: .w), // Zaniah
        Star(ra: 13.5783, dec: -0.5958, mag: 3.38, tint: .w), // Heze
        Star(ra: 22.9608, dec: -29.6222, mag: 1.16, tint: .w), // Fomalhaut
        Star(ra: 9.4598, dec: -8.6586, mag: 1.98, tint: .o), // Alphard
        Star(ra: 13.3154, dec: -23.1716, mag: 3, tint: .y),
        Star(ra: 2.1196, dec: 23.4624, mag: 2, tint: .o), // Hamal
        Star(ra: 1.9107, dec: 20.808, mag: 2.64, tint: .w), // Sheratan
        Star(ra: 0.7265, dec: -17.9866, mag: 2.04, tint: .o), // Diphda
        Star(ra: 3.038, dec: 4.0897, mag: 2.54, tint: .r), // Menkar
        Star(ra: 2.3224, dec: -2.9776, mag: 3.04, tint: .r), // Mira
        Star(ra: 17.5822, dec: 12.56, mag: 2.08, tint: .w), // Rasalhague
        Star(ra: 17.173, dec: -15.7249, mag: 2.43, tint: .w), // Sabik
        Star(ra: 17.7245, dec: 4.5673, mag: 2.77, tint: .o), // Cebalrai
        Star(ra: 16.6194, dec: -10.5671, mag: 2.56, tint: .b),
        Star(ra: 16.2391, dec: -3.6943, mag: 2.73, tint: .r), // Yed Prior
        Star(ra: 15.7378, dec: 6.4256, mag: 2.63, tint: .o), // Unukalhai
        Star(ra: 18.3551, dec: -2.8988, mag: 3.23, tint: .o),
        Star(ra: 14.848, dec: -16.0418, mag: 2.75, tint: .w), // Zubenelgenubi
        Star(ra: 15.2835, dec: -9.3829, mag: 2.61, tint: .b), // Zubeneschamali
        Star(ra: 22.0964, dec: -0.3199, mag: 2.95, tint: .y), // Sadalmelik
        Star(ra: 21.526, dec: -5.5712, mag: 2.9, tint: .y), // Sadalsuud
        Star(ra: 22.9108, dec: -15.8208, mag: 3.27, tint: .w), // Skat
        Star(ra: 21.784, dec: -16.1273, mag: 2.87, tint: .w), // Deneb Algedi
        Star(ra: 20.3502, dec: -14.7814, mag: 3.08, tint: .y), // Dabih
        Star(ra: 5.5455, dec: -17.8223, mag: 2.58, tint: .w), // Arneb
        Star(ra: 5.4707, dec: -20.7594, mag: 2.84, tint: .y), // Nihal
        Star(ra: 5.6608, dec: -34.0741, mag: 2.65, tint: .b), // Phact
        Star(ra: 5.1308, dec: -5.0864, mag: 2.79, tint: .w), // Cursa
        Star(ra: 3.9672, dec: -13.5085, mag: 2.97, tint: .r), // Zaurak
        Star(ra: 8.0597, dec: -40.0031, mag: 2.21, tint: .b), // Naos
        Star(ra: 8.1255, dec: -24.3043, mag: 2.81, tint: .w), // Tureis
        Star(ra: 7.2857, dec: -37.0975, mag: 2.7, tint: .o),
        Star(ra: 12.9338, dec: 38.3184, mag: 2.89, tint: .w), // Cor Caroli
        Star(ra: 14.0731, dec: 64.3759, mag: 3.65, tint: .w), // Thuban
        Star(ra: 17.9434, dec: 51.4889, mag: 2.23, tint: .o), // Eltanin
        Star(ra: 17.5072, dec: 52.3014, mag: 2.79, tint: .y), // Rastaban
        Star(ra: 16.3999, dec: 61.5142, mag: 2.73, tint: .y),
        Star(ra: 19.2093, dec: 67.6615, mag: 3.07, tint: .y), // Altais
        Star(ra: 17.1464, dec: 65.7147, mag: 3.17, tint: .b),
        Star(ra: 14.1114, dec: -36.37, mag: 2.06, tint: .o), // Menkent
        Star(ra: 12.2634, dec: -17.5419, mag: 2.59, tint: .b), // Gienah
        Star(ra: 12.5731, dec: -23.3968, mag: 2.65, tint: .y), // Kraz
        Star(ra: 12.4977, dec: -16.5154, mag: 2.95, tint: .w), // Algorab
        Star(ra: 12.1688, dec: -22.6198, mag: 3, tint: .o), // Minkar
        Star(ra: 9.3509, dec: 34.3926, mag: 3.14, tint: .o),
        Star(ra: 8.5044, dec: 60.7181, mag: 3.36, tint: .y), // Muscida
        Star(ra: 8.9862, dec: 48.0418, mag: 3.14, tint: .w), // Talitha
        Star(ra: 10.3722, dec: 41.4995, mag: 3.06, tint: .r), // Tania Australis
        Star(ra: 11.161, dec: 44.4985, mag: 3.01, tint: .o),
        Star(ra: 2.1591, dec: 34.9873, mag: 3, tint: .w),
        Star(ra: 1.8847, dec: 29.5789, mag: 3.42, tint: .w), // Mothallah
        Star(ra: 20.6258, dec: 14.5951, mag: 3.64, tint: .w), // Rotanev
    ]

    /// Stick figures: a name and pairs of indexes into `catalog`.
    public static let figures: [Figure] = [
        Figure(name: "Orion", segments: [(0, 7), (7, 2), (0, 4), (2, 6), (4, 5), (5, 6), (4, 3), (6, 1)]),
        Figure(name: "Taurus", segments: [(11, 9), (9, 15), (15, 12), (12, 13), (13, 14), (14, 10)]),
        Figure(name: "Gemini", segments: [(22, 23), (22, 25), (25, 26), (26, 28), (23, 27), (27, 24)]),
        Figure(name: "Auriga", segments: [(29, 30), (30, 31), (31, 10), (10, 32), (32, 33), (33, 29)]),
        Figure(name: "Canis Major", segments: [(35, 34), (34, 37), (37, 36), (37, 38), (36, 39)]),
        Figure(name: "Canis Minor", segments: [(40, 41)]),
        Figure(name: "Leo", segments: [(42, 47), (47, 44), (44, 50), (50, 49), (49, 48), (44, 45), (45, 43), (43, 46), (46, 42)]),
        Figure(name: "Big Dipper", segments: [(51, 52), (52, 53), (53, 54), (54, 51), (54, 55), (55, 56), (56, 57)]),
        Figure(name: "Little Dipper", segments: [(58, 61), (61, 62), (62, 63), (63, 59), (59, 60), (60, 64), (64, 63)]),
        Figure(name: "Cassiopeia", segments: [(65, 66), (66, 67), (67, 68), (68, 69)]),
        Figure(name: "Cepheus", segments: [(70, 71), (71, 72), (72, 73), (73, 74), (74, 70)]),
        Figure(name: "Perseus", segments: [(81, 77), (77, 75), (75, 78), (78, 79), (79, 80), (75, 76)]),
        Figure(name: "Andromeda", segments: [(82, 83), (83, 84), (84, 85)]),
        Figure(name: "Pegasus", segments: [(86, 87), (87, 82), (82, 88), (88, 86), (86, 90), (90, 91), (91, 89), (87, 92)]),
        Figure(name: "Cygnus", segments: [(93, 94), (94, 97), (96, 94), (94, 95), (95, 98)]),
        Figure(name: "Lyra", segments: [(99, 102), (102, 100), (100, 101), (101, 103), (103, 102)]),
        Figure(name: "Aquila", segments: [(105, 104), (104, 106), (106, 109), (104, 107), (107, 108), (107, 110)]),
        Figure(name: "Scorpius", segments: [(112, 113), (113, 114), (113, 115), (115, 111), (111, 116), (116, 117), (117, 118), (118, 119), (119, 120), (120, 121), (121, 122), (122, 123), (123, 124), (124, 125)]),
        Figure(name: "Sagittarius", segments: [(133, 126), (133, 127), (127, 126), (127, 128), (128, 131), (127, 131), (131, 129), (129, 132), (132, 130), (130, 131), (130, 126)]),
        Figure(name: "Bootes", segments: [(134, 135), (135, 136), (136, 137), (137, 138), (138, 139), (139, 134), (134, 140)]),
        Figure(name: "Corona Borealis", segments: [(143, 142), (142, 141), (141, 144), (144, 145), (145, 146)]),
        Figure(name: "Hercules", segments: [(147, 148), (148, 149), (149, 150), (150, 147), (147, 151), (150, 153), (153, 152)]),
        Figure(name: "Virgo", segments: [(158, 159), (159, 155), (155, 157), (157, 156), (155, 154), (157, 160), (160, 154)]),
    ]
}
