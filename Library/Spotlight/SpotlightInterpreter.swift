//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation

struct SpotlightInterpreter {
    private static let codeAliases: [String: String] = [
        "₽": "RUB", "РУБ": "RUB", "RUR": "RUB",
        "РУБЛЬ": "RUB", "РУБЛЯ": "RUB", "РУБЛЕЙ": "RUB",
        "$": "USD", "ДОЛ": "USD", "ДОЛЛ": "USD",
        "ДОЛЛАР": "USD", "ДОЛЛАРА": "USD", "ДОЛЛАРОВ": "USD", "ДОЛЛАРЫ": "USD",
        "БАКС": "USD", "БАКСОВ": "USD",
        "DOLLAR": "USD", "DOLLARS": "USD",
        "€": "EUR", "ЕВРО": "EUR", "EURO": "EUR", "EUROS": "EUR",
        "£": "GBP", "ФУНТ": "GBP", "ФУНТА": "GBP", "ФУНТОВ": "GBP", "POUND": "GBP", "POUNDS": "GBP",
        "¥": "JPY", "ЙЕН": "JPY", "ЙЕНА": "JPY", "ЙЕНЫ": "JPY", "ЙЕНОВ": "JPY",
        "ИЕН": "JPY", "ИЕНА": "JPY", "ИЕНЫ": "JPY", "ИЕНОВ": "JPY", "YEN": "JPY", "YENS": "JPY",
        "元": "CNY", "ЮАН": "CNY", "ЮАНЬ": "CNY", "ЮАНЯ": "CNY", "ЮАНЕЙ": "CNY", "YUAN": "CNY",
    ]

    struct Features {
        var applications = true
        var calculator = true
        var converters = true
        var time = true
        var weather = true
        var webSearch = true
        var files = true
        var actions = true
        var targetCurrency = "RUB"
        var mail = true
        var calendar = true

        init(
            applications: Bool = true,
            calculator: Bool = true,
            converters: Bool = true,
            time: Bool = true,
            weather: Bool = true,
            webSearch: Bool = true,
            files: Bool = true,
            actions: Bool = true,
            targetCurrency: String = "RUB",
            mail: Bool = true,
            calendar: Bool = true
        ) {
            self.applications = applications
            self.calculator = calculator
            self.converters = converters
            self.time = time
            self.weather = weather
            self.webSearch = webSearch
            self.files = files
            self.actions = actions
            self.targetCurrency = targetCurrency
            self.mail = mail
            self.calendar = calendar
        }
    }

    static func interpret(_ input: String, features: Features = Features()) -> SpotlightIntent? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if features.calculator,
           let expression = SpotlightLanguageParser.arithmeticExpression(text),
           let value = evaluate(expression)
        {
            return .calculation(expression: text, value: value)
        }
        if features.converters, let request = unitConversion(text) { return request }
        if features.converters, let request = conversion(text, target: features.targetCurrency) { return request }
        if features.time, let request = timeRequest(text) { return request }
        if let request = personalQueryRequest(text) {
            switch request {
            case .mailSearch where features.mail: return request
            case .calendarSearch where features.calendar: return request
            default: break
            }
        }
        if features.weather, let request = weatherRequest(text) { return request }
        if features.files, let request = fileRequest(text) { return request }
        if features.actions, let request = actionRequest(text) { return request }
        if features.calculator {
            if let percent = percentExpression(text), let value = evaluate(percent.expression) {
                return .calculation(expression: percent.display, value: value)
            }
            if let expression = mathExpression(text), let value = evaluate(expression) {
                return .calculation(expression: expression, value: value)
            }
        }
        if features.applications, let query = applicationQuery(text) { return .application(query) }
        return nil
    }

    private static func makeRegex(_ pattern: String) -> Regex<AnyRegexOutput> {
        let source: String = pattern
        return try! Regex(source)
    }

    // Units

    private static let unitDays = UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400))
    private static let unitWeeks = UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800))
    nonisolated(unsafe) private static let unitPattern = makeRegex(#"^([+-]?(?:[0-9]+(?:[.,][0-9]+)?|[.,][0-9]+))\s*([^\s0-9]+)(?:\s+(?:in|to|в)\s+([^\s0-9]+))?$"#)

    private static let unitAliases: [String: Dimension] = [
        // Length
        "мм": UnitLength.millimeters, "mm": UnitLength.millimeters,
        "миллиметр": UnitLength.millimeters, "миллиметра": UnitLength.millimeters, "миллиметров": UnitLength.millimeters, "миллиметры": UnitLength.millimeters,
        "millimeter": UnitLength.millimeters, "millimeters": UnitLength.millimeters,
        "см": UnitLength.centimeters, "cm": UnitLength.centimeters,
        "сантиметр": UnitLength.centimeters, "сантиметра": UnitLength.centimeters, "сантиметров": UnitLength.centimeters, "сантиметры": UnitLength.centimeters,
        "centimeter": UnitLength.centimeters, "centimeters": UnitLength.centimeters,
        "м": UnitLength.meters, "m": UnitLength.meters,
        "метр": UnitLength.meters, "метра": UnitLength.meters, "метров": UnitLength.meters, "метры": UnitLength.meters,
        "meter": UnitLength.meters, "meters": UnitLength.meters, "metre": UnitLength.meters, "metres": UnitLength.meters,
        "км": UnitLength.kilometers, "km": UnitLength.kilometers,
        "километр": UnitLength.kilometers, "километра": UnitLength.kilometers, "километров": UnitLength.kilometers, "километры": UnitLength.kilometers,
        "kilometer": UnitLength.kilometers, "kilometers": UnitLength.kilometers, "kilometre": UnitLength.kilometers, "kilometres": UnitLength.kilometers,
        "мили": UnitLength.miles, "миль": UnitLength.miles, "миля": UnitLength.miles, "mi": UnitLength.miles, "mile": UnitLength.miles, "miles": UnitLength.miles,
        "ярд": UnitLength.yards, "ярда": UnitLength.yards, "ярдов": UnitLength.yards, "ярды": UnitLength.yards, "yd": UnitLength.yards, "yard": UnitLength.yards, "yards": UnitLength.yards,
        "фт": UnitLength.feet, "фут": UnitLength.feet, "фута": UnitLength.feet, "футов": UnitLength.feet, "футы": UnitLength.feet,
        "ft": UnitLength.feet, "foot": UnitLength.feet, "feet": UnitLength.feet,
        "дюйм": UnitLength.inches, "дюйма": UnitLength.inches, "дюймов": UnitLength.inches, "дюймы": UnitLength.inches,
        "in": UnitLength.inches, "inch": UnitLength.inches, "inches": UnitLength.inches,
        "морск": UnitLength.nauticalMiles, "nm": UnitLength.nauticalMiles, "nmi": UnitLength.nauticalMiles,
        // Mass
        "мг": UnitMass.milligrams, "mg": UnitMass.milligrams,
        "миллиграмм": UnitMass.milligrams, "миллиграмма": UnitMass.milligrams, "миллиграммов": UnitMass.milligrams, "миллиграммы": UnitMass.milligrams,
        "milligram": UnitMass.milligrams, "milligrams": UnitMass.milligrams,
        "г": UnitMass.grams, "гр": UnitMass.grams, "g": UnitMass.grams,
        "грамм": UnitMass.grams, "грамма": UnitMass.grams, "граммов": UnitMass.grams, "граммы": UnitMass.grams, "gram": UnitMass.grams, "grams": UnitMass.grams,
        "кг": UnitMass.kilograms, "kg": UnitMass.kilograms,
        "килограмм": UnitMass.kilograms, "килограмма": UnitMass.kilograms, "килограммов": UnitMass.kilograms, "килограммы": UnitMass.kilograms,
        "kilogram": UnitMass.kilograms, "kilograms": UnitMass.kilograms,
        "т": UnitMass.metricTons, "тонна": UnitMass.metricTons, "тонны": UnitMass.metricTons, "тонн": UnitMass.metricTons, "t": UnitMass.metricTons,
        "ton": UnitMass.metricTons, "tons": UnitMass.metricTons, "tonne": UnitMass.metricTons, "tonnes": UnitMass.metricTons,
        "фунт": UnitMass.pounds, "фунта": UnitMass.pounds, "фунтов": UnitMass.pounds, "фунты": UnitMass.pounds,
        "lb": UnitMass.pounds, "lbs": UnitMass.pounds, "pound": UnitMass.pounds, "pounds": UnitMass.pounds,
        "унция": UnitMass.ounces, "унции": UnitMass.ounces, "унций": UnitMass.ounces, "oz": UnitMass.ounces, "ounce": UnitMass.ounces, "ounces": UnitMass.ounces,
        "стоун": UnitMass.stones, "ст": UnitMass.stones, "st": UnitMass.stones, "stone": UnitMass.stones, "stones": UnitMass.stones,
        // Duration
        "мс": UnitDuration.milliseconds, "ms": UnitDuration.milliseconds,
        "миллисекунда": UnitDuration.milliseconds, "миллисекунды": UnitDuration.milliseconds, "миллисекунд": UnitDuration.milliseconds,
        "millisecond": UnitDuration.milliseconds, "milliseconds": UnitDuration.milliseconds,
        "с": UnitDuration.seconds, "сек": UnitDuration.seconds, "s": UnitDuration.seconds, "sec": UnitDuration.seconds, "secs": UnitDuration.seconds,
        "секунда": UnitDuration.seconds, "секунды": UnitDuration.seconds, "секунд": UnitDuration.seconds, "second": UnitDuration.seconds, "seconds": UnitDuration.seconds,
        "мин": UnitDuration.minutes, "min": UnitDuration.minutes, "mins": UnitDuration.minutes,
        "минута": UnitDuration.minutes, "минуты": UnitDuration.minutes, "минут": UnitDuration.minutes, "minute": UnitDuration.minutes, "minutes": UnitDuration.minutes,
        "ч": UnitDuration.hours, "час": UnitDuration.hours, "часа": UnitDuration.hours, "часов": UnitDuration.hours,
        "h": UnitDuration.hours, "hr": UnitDuration.hours, "hrs": UnitDuration.hours, "hour": UnitDuration.hours, "hours": UnitDuration.hours,
        "д": unitDays, "день": unitDays, "дня": unitDays, "дней": unitDays, "day": unitDays, "days": unitDays,
        "нед": unitWeeks, "неделя": unitWeeks, "недели": unitWeeks, "недель": unitWeeks, "wk": unitWeeks, "week": unitWeeks, "weeks": unitWeeks,
        // Temperature
        "°c": UnitTemperature.celsius, "c": UnitTemperature.celsius, "°с": UnitTemperature.celsius,
        "цельсий": UnitTemperature.celsius, "цельсия": UnitTemperature.celsius, "celsius": UnitTemperature.celsius,
        "°f": UnitTemperature.fahrenheit, "f": UnitTemperature.fahrenheit,
        "фаренгейт": UnitTemperature.fahrenheit, "фаренгейта": UnitTemperature.fahrenheit, "fahrenheit": UnitTemperature.fahrenheit,
        "k": UnitTemperature.kelvin, "к": UnitTemperature.kelvin, "кельвин": UnitTemperature.kelvin, "кельвинов": UnitTemperature.kelvin, "kelvin": UnitTemperature.kelvin,
        // Volume
        "мл": UnitVolume.milliliters, "ml": UnitVolume.milliliters,
        "миллилитр": UnitVolume.milliliters, "миллилитра": UnitVolume.milliliters, "миллилитров": UnitVolume.milliliters, "миллилитры": UnitVolume.milliliters,
        "milliliter": UnitVolume.milliliters, "milliliters": UnitVolume.milliliters, "millilitre": UnitVolume.milliliters, "millilitres": UnitVolume.milliliters,
        "л": UnitVolume.liters, "l": UnitVolume.liters,
        "литр": UnitVolume.liters, "литра": UnitVolume.liters, "литров": UnitVolume.liters, "литры": UnitVolume.liters,
        "liter": UnitVolume.liters, "liters": UnitVolume.liters, "litre": UnitVolume.liters, "litres": UnitVolume.liters,
        "галлон": UnitVolume.gallons, "галлона": UnitVolume.gallons, "галлонов": UnitVolume.gallons, "галлоны": UnitVolume.gallons,
        "gal": UnitVolume.gallons, "gallon": UnitVolume.gallons, "gallons": UnitVolume.gallons,
        "пинт": UnitVolume.pints, "пинта": UnitVolume.pints, "пинты": UnitVolume.pints, "pt": UnitVolume.pints, "pint": UnitVolume.pints, "pints": UnitVolume.pints,
        "чаш": UnitVolume.cups, "чашка": UnitVolume.cups, "чашки": UnitVolume.cups, "чашек": UnitVolume.cups, "cup": UnitVolume.cups, "cups": UnitVolume.cups,
        "стл": UnitVolume.tablespoons, "tbsp": UnitVolume.tablespoons, "tablespoon": UnitVolume.tablespoons, "tablespoons": UnitVolume.tablespoons,
        "чл": UnitVolume.teaspoons, "tsp": UnitVolume.teaspoons, "teaspoon": UnitVolume.teaspoons, "teaspoons": UnitVolume.teaspoons,
        "floz": UnitVolume.fluidOunces, "fl.oz": UnitVolume.fluidOunces, "fluidounce": UnitVolume.fluidOunces, "fluidounces": UnitVolume.fluidOunces,
        // Data
        "б": UnitInformationStorage.bytes, "b": UnitInformationStorage.bytes,
        "байт": UnitInformationStorage.bytes, "байта": UnitInformationStorage.bytes, "байтов": UnitInformationStorage.bytes, "byte": UnitInformationStorage.bytes, "bytes": UnitInformationStorage.bytes,
        "бит": UnitInformationStorage.bits, "bit": UnitInformationStorage.bits, "bits": UnitInformationStorage.bits,
        "кб": UnitInformationStorage.kilobytes, "kb": UnitInformationStorage.kilobytes,
        "килобайт": UnitInformationStorage.kilobytes, "килобайта": UnitInformationStorage.kilobytes, "килобайтов": UnitInformationStorage.kilobytes,
        "kilobyte": UnitInformationStorage.kilobytes, "kilobytes": UnitInformationStorage.kilobytes,
        "мб": UnitInformationStorage.megabytes, "mb": UnitInformationStorage.megabytes,
        "мегабайт": UnitInformationStorage.megabytes, "мегабайта": UnitInformationStorage.megabytes, "мегабайтов": UnitInformationStorage.megabytes,
        "megabyte": UnitInformationStorage.megabytes, "megabytes": UnitInformationStorage.megabytes,
        "гб": UnitInformationStorage.gigabytes, "gb": UnitInformationStorage.gigabytes,
        "гигабайт": UnitInformationStorage.gigabytes, "гигабайта": UnitInformationStorage.gigabytes, "гигабайтов": UnitInformationStorage.gigabytes,
        "gigabyte": UnitInformationStorage.gigabytes, "gigabytes": UnitInformationStorage.gigabytes,
        "тб": UnitInformationStorage.terabytes, "tb": UnitInformationStorage.terabytes,
        "терабайт": UnitInformationStorage.terabytes, "терабайта": UnitInformationStorage.terabytes, "терабайтов": UnitInformationStorage.terabytes,
        "terabyte": UnitInformationStorage.terabytes, "terabytes": UnitInformationStorage.terabytes,
        // Speed
        "км/ч": UnitSpeed.kilometersPerHour, "km/h": UnitSpeed.kilometersPerHour, "kmh": UnitSpeed.kilometersPerHour, "kph": UnitSpeed.kilometersPerHour,
        "м/с": UnitSpeed.metersPerSecond, "m/s": UnitSpeed.metersPerSecond, "mps": UnitSpeed.metersPerSecond,
        "миль/ч": UnitSpeed.milesPerHour, "mph": UnitSpeed.milesPerHour,
        "узел": UnitSpeed.knots, "узла": UnitSpeed.knots, "узлов": UnitSpeed.knots, "kn": UnitSpeed.knots, "kt": UnitSpeed.knots, "knot": UnitSpeed.knots, "knots": UnitSpeed.knots,
        // Area
        "мм²": UnitArea.squareMillimeters, "mm2": UnitArea.squareMillimeters, "мм2": UnitArea.squareMillimeters,
        "см²": UnitArea.squareCentimeters, "cm2": UnitArea.squareCentimeters, "см2": UnitArea.squareCentimeters,
        "м²": UnitArea.squareMeters, "m2": UnitArea.squareMeters, "м2": UnitArea.squareMeters,
        "км²": UnitArea.squareKilometers, "km2": UnitArea.squareKilometers, "км2": UnitArea.squareKilometers,
        "га": UnitArea.hectares, "ha": UnitArea.hectares, "гектар": UnitArea.hectares, "гектара": UnitArea.hectares, "гектаров": UnitArea.hectares,
        "hectare": UnitArea.hectares, "hectares": UnitArea.hectares,
        "акр": UnitArea.acres, "акра": UnitArea.acres, "акров": UnitArea.acres, "acre": UnitArea.acres, "acres": UnitArea.acres,
        "фт²": UnitArea.squareFeet, "ft2": UnitArea.squareFeet, "sqft": UnitArea.squareFeet,
        // Pressure
        "па": UnitPressure.newtonsPerMetersSquared, "pa": UnitPressure.newtonsPerMetersSquared,
        "паскаль": UnitPressure.newtonsPerMetersSquared, "паскаля": UnitPressure.newtonsPerMetersSquared, "паскалей": UnitPressure.newtonsPerMetersSquared,
        "pascal": UnitPressure.newtonsPerMetersSquared, "pascals": UnitPressure.newtonsPerMetersSquared,
        "кпа": UnitPressure.kilopascals, "kpa": UnitPressure.kilopascals, "kilopascal": UnitPressure.kilopascals, "kilopascals": UnitPressure.kilopascals,
        "мпа": UnitPressure.megapascals, "mpa": UnitPressure.megapascals, "megapascal": UnitPressure.megapascals, "megapascals": UnitPressure.megapascals,
        "бар": UnitPressure.bars, "bar": UnitPressure.bars, "bars": UnitPressure.bars,
        "мбар": UnitPressure.millibars, "mbar": UnitPressure.millibars, "millibar": UnitPressure.millibars, "millibars": UnitPressure.millibars,
        "psi": UnitPressure.poundsForcePerSquareInch, "ммрт": UnitPressure.millimetersOfMercury, "mmhg": UnitPressure.millimetersOfMercury,
        // Energy
        "дж": UnitEnergy.joules, "j": UnitEnergy.joules, "джоуль": UnitEnergy.joules, "джоуля": UnitEnergy.joules, "джоулей": UnitEnergy.joules,
        "joule": UnitEnergy.joules, "joules": UnitEnergy.joules,
        "кдж": UnitEnergy.kilojoules, "kj": UnitEnergy.kilojoules,
        "килоджоуль": UnitEnergy.kilojoules, "килоджоуля": UnitEnergy.kilojoules, "килоджоулей": UnitEnergy.kilojoules,
        "kilojoule": UnitEnergy.kilojoules, "kilojoules": UnitEnergy.kilojoules,
        "кал": UnitEnergy.calories, "cal": UnitEnergy.calories, "калория": UnitEnergy.calories, "калории": UnitEnergy.calories, "калорий": UnitEnergy.calories,
        "calorie": UnitEnergy.calories, "calories": UnitEnergy.calories,
        "ккал": UnitEnergy.kilocalories, "kcal": UnitEnergy.kilocalories,
        "килокалория": UnitEnergy.kilocalories, "килокалории": UnitEnergy.kilocalories, "килокалорий": UnitEnergy.kilocalories,
        "kilocalorie": UnitEnergy.kilocalories, "kilocalories": UnitEnergy.kilocalories,
        "квтч": UnitEnergy.kilowattHours, "kwh": UnitEnergy.kilowattHours, "kilowatthour": UnitEnergy.kilowattHours, "kilowatthours": UnitEnergy.kilowattHours,
        // Power
        "вт": UnitPower.watts, "w": UnitPower.watts, "ватт": UnitPower.watts, "ватта": UnitPower.watts, "ваттов": UnitPower.watts, "watt": UnitPower.watts, "watts": UnitPower.watts,
        "квт": UnitPower.kilowatts, "kw": UnitPower.kilowatts, "киловатт": UnitPower.kilowatts, "киловатта": UnitPower.kilowatts, "киловаттов": UnitPower.kilowatts,
        "kilowatt": UnitPower.kilowatts, "kilowatts": UnitPower.kilowatts,
        "лс": UnitPower.horsepower, "hp": UnitPower.horsepower,
    ]

    static func unitConversion(_ text: String) -> SpotlightIntent? {
        guard let match = numberWordsToDigits(text).wholeMatch(of: unitPattern),
            let amountText = match.output[1].substring,
            let amount = Double(amountText.replacingOccurrences(of: ",", with: ".")),
            let fromText = match.output[2].substring?.lowercased().trimmingCharacters(in: .punctuationCharacters),
            let from = unitAliases[fromText]
        else { return nil }
        let target: Dimension
        if let toText = match.output[3].substring?.lowercased().trimmingCharacters(in: .punctuationCharacters) {
            guard let unit = unitAliases[toText] else { return nil }
            target = unit
        } else {
            guard let fallback = defaultUnit(for: from) else { return nil }
            target = fallback
        }
        guard compatibleUnits(from, target) else { return nil }
        let value = Measurement(value: amount, unit: from).converted(to: target).value
        guard value.isFinite else { return nil }
        return .unitConversion(amount: amount, from: fromText, to: target.symbol, value: value)
    }

    private static func compatibleUnits(_ from: Dimension, _ to: Dimension) -> Bool {
        switch (from, to) {
        case (is UnitLength, is UnitLength), (is UnitMass, is UnitMass), (is UnitDuration, is UnitDuration),
            (is UnitTemperature, is UnitTemperature), (is UnitVolume, is UnitVolume),
            (is UnitInformationStorage, is UnitInformationStorage), (is UnitSpeed, is UnitSpeed),
            (is UnitArea, is UnitArea), (is UnitPressure, is UnitPressure), (is UnitEnergy, is UnitEnergy),
            (is UnitPower, is UnitPower):
            true
        default: false
        }
    }

    private static func defaultUnit(for dimension: Dimension) -> Dimension? {
        switch dimension {
        case is UnitLength:
            if dimension == UnitLength.kilometers { return UnitLength.miles }
            if dimension == UnitLength.miles { return UnitLength.kilometers }
            if dimension == UnitLength.centimeters { return UnitLength.inches }
            if dimension == UnitLength.inches { return UnitLength.centimeters }
            if dimension == UnitLength.meters { return UnitLength.feet }
            if dimension == UnitLength.feet { return UnitLength.meters }
            return UnitLength.kilometers
        case is UnitMass:
            if dimension == UnitMass.kilograms { return UnitMass.pounds }
            if dimension == UnitMass.pounds { return UnitMass.kilograms }
            if dimension == UnitMass.grams { return UnitMass.kilograms }
            if dimension == UnitMass.milligrams { return UnitMass.grams }
            if dimension == UnitMass.ounces { return UnitMass.grams }
            return UnitMass.kilograms
        case is UnitDuration:
            if dimension == UnitDuration.milliseconds { return UnitDuration.seconds }
            if dimension == UnitDuration.seconds { return UnitDuration.milliseconds }
            if dimension == UnitDuration.minutes { return UnitDuration.seconds }
            if dimension == UnitDuration.hours { return UnitDuration.minutes }
            if dimension == unitDays { return UnitDuration.hours }
            if dimension == unitWeeks { return unitDays }
            return UnitDuration.seconds
        case is UnitTemperature: return dimension == UnitTemperature.celsius ? UnitTemperature.fahrenheit : UnitTemperature.celsius
        case is UnitVolume: return dimension == UnitVolume.liters ? UnitVolume.gallons : UnitVolume.liters
        case is UnitInformationStorage: return dimension == UnitInformationStorage.gigabytes ? UnitInformationStorage.megabytes : UnitInformationStorage.gigabytes
        case is UnitSpeed: return dimension == UnitSpeed.kilometersPerHour ? UnitSpeed.milesPerHour : UnitSpeed.kilometersPerHour
        case is UnitArea: return dimension == UnitArea.squareMeters ? UnitArea.hectares : UnitArea.squareMeters
        case is UnitPressure: return dimension == UnitPressure.bars ? UnitPressure.kilopascals : UnitPressure.bars
        case is UnitEnergy: return dimension == UnitEnergy.kilocalories ? UnitEnergy.kilojoules : UnitEnergy.kilocalories
        case is UnitPower: return dimension == UnitPower.horsepower ? UnitPower.kilowatts : UnitPower.horsepower
        default: return nil
        }
    }

    // Time and dates

    private static let cityZones: [String: String] = [
        "москва": "Europe/Moscow", "moscow": "Europe/Moscow", "мск": "Europe/Moscow",
        "лондон": "Europe/London", "london": "Europe/London",
        "париж": "Europe/Paris", "paris": "Europe/Paris",
        "берлин": "Europe/Berlin", "berlin": "Europe/Berlin",
        "токио": "Asia/Tokyo", "tokyo": "Asia/Tokyo",
        "пекин": "Asia/Shanghai", "beijing": "Asia/Shanghai", "китай": "Asia/Shanghai",
        "дубай": "Asia/Dubai", "dubai": "Asia/Dubai", "оаэ": "Asia/Dubai",
        "нью-йорк": "America/New_York", "new york": "America/New_York", "нью йорк": "America/New_York",
        "лос-анджелес": "America/Los_Angeles", "los angeles": "America/Los_Angeles", "ла": "America/Los_Angeles",
        "чикаго": "America/Chicago", "chicago": "America/Chicago",
        "сидней": "Australia/Sydney", "sydney": "Australia/Sydney",
        "санкт-петербург": "Europe/Moscow", "питер": "Europe/Moscow", "spb": "Europe/Moscow",
        "екатеринбург": "Asia/Yekaterinburg", "екб": "Asia/Yekaterinburg",
        "новосибирск": "Asia/Novosibirsk",
        "владивосток": "Asia/Vladivostok",
        "калининград": "Europe/Kaliningrad",
        "самара": "Europe/Samara",
        "иркутск": "Asia/Irkutsk",
        "красноярск": "Asia/Krasnoyarsk",
        "казань": "Europe/Moscow",
        "стамбул": "Europe/Istanbul", "istanbul": "Europe/Istanbul",
        "дубаи": "Asia/Dubai",
        "сингапур": "Asia/Singapore", "singapore": "Asia/Singapore",
        "сеул": "Asia/Seoul", "seoul": "Asia/Seoul",
        "гонконг": "Asia/Hong_Kong", "hong kong": "Asia/Hong_Kong",
        "бангкок": "Asia/Bangkok", "bangkok": "Asia/Bangkok",
        "тель-авив": "Asia/Jerusalem", "tel aviv": "Asia/Jerusalem",
        "рим": "Europe/Rome", "rome": "Europe/Rome",
        "мадрид": "Europe/Madrid", "madrid": "Europe/Madrid",
        "амстердам": "Europe/Amsterdam", "amsterdam": "Europe/Amsterdam",
        "прага": "Europe/Prague", "prague": "Europe/Prague",
        "варшава": "Europe/Warsaw", "warsaw": "Europe/Warsaw",
        "киев": "Europe/Kyiv", "kyiv": "Europe/Kyiv",
        "минск": "Europe/Minsk", "minsk": "Europe/Minsk",
        "астана": "Asia/Almaty", "алматы": "Asia/Almaty", "almaty": "Asia/Almaty",
        "ташкент": "Asia/Tashkent", "tashkent": "Asia/Tashkent",
        "баку": "Asia/Baku", "baku": "Asia/Baku",
        "ереван": "Asia/Yerevan", "yerevan": "Asia/Yerevan",
        "тбилиси": "Asia/Tbilisi", "tbilisi": "Asia/Tbilisi",
    ]

    nonisolated(unsafe) private static let daysFromPatternRegex = makeRegex(#"^(?:через|in)\s+([0-9]+)\s*(?:дней|дня|день|days?|d)$"#)
    nonisolated(unsafe) private static let daysUntilPatternRegex = makeRegex(#"^(?:сколько дней до|days until|сколько осталось до)\s+(.+)$"#)
    nonisolated(unsafe) private static let weekdayPatternRegex = makeRegex(#"^(?:какой день|what day is)\s+(.+)$"#)
    nonisolated(unsafe) private static let timerPatternRegex = makeRegex(#"^(?:таймер|timer|напомни через)\s+([0-9]+(?:[.,][0-9]+)?)\s*(минут\w*|мин|minutes?|min|m|час\w*|hours?|hrs?|h)$"#)

    static func timeRequest(_ text: String) -> SpotlightIntent? {
        let lower = text.lowercased()
        for prefix in ["время в ", "time in ", "который час в ", "который час ", "what time in ", "часовой пояс "] {
            if lower.hasPrefix(prefix) {
                let city = String(lower.dropFirst(prefix.count)).trimmingCharacters(in: .punctuationCharacters)
                    .trimmingCharacters(in: .whitespaces)
                if let zone = cityZones[city] { return .worldClock(zone: zone) }
                return nil
            }
        }
        if let zone = cityZones[lower] { return .worldClock(zone: zone) }
        if let days = daysFromPattern(lower) { return .dateAnswer(days) }
        if let days = daysUntilPattern(lower) { return .dateAnswer(days) }
        if let weekday = weekdayOfDate(lower) { return .dateAnswer(weekday) }
        if let minutes = timerPattern(lower) { return .timer(minutes: minutes) }
        return nil
    }

    static func weatherRequest(_ text: String, now: Date = Date()) -> SpotlightIntent? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let trigger = makeRegex(#"(?i)^(?:какая\s+|какой\s+)?(?:погода\b|weather\b|(?:будет\s+ли\s+)?(?:дождь|снег|rain|snow)\b)"#)
        guard let match = trimmed.firstMatch(of: trigger), match.range.lowerBound == trimmed.startIndex else { return nil }
        var remainder = String(trimmed[match.range.upperBound...])
        var dayOffset = 0
        let days: [(String, Int)] = [
            (#"(?i)\b(?:на\s+)?послезавтра\b|\bday\s+after\s+tomorrow\b"#, 2),
            (#"(?i)\b(?:на\s+)?завтра\b|\btomorrow\b"#, 1),
            (#"(?i)\b(?:на\s+)?сегодня\b|\btoday\b"#, 0),
            (#"(?i)\bсейчас\b|\bnow\b"#, 0),
        ]
        for (pattern, offset) in days {
            let updated = remainder.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
            if updated != remainder {
                remainder = updated
                dayOffset = offset
                break
            }
        }
        remainder = remainder.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "?!")))
        let connector = makeRegex(#"(?i)^(?:в|in|на)\s+"#)
        while let match = remainder.firstMatch(of: connector), match.range.lowerBound == remainder.startIndex {
            remainder = String(remainder[match.range.upperBound...])
        }
        let location = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let date = Calendar.current.date(byAdding: .day, value: dayOffset, to: now) else { return nil }
        return .weather(location: location.isEmpty ? nil : location, date: date)
    }

    static func personalQueryRequest(_ text: String, now: Date = Date()) -> SpotlightIntent? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let actionPrefixes = [
            "напомни", "напомнить", "создай", "создать", "добавь", "добавить", "сделай", "сделать", "запланируй",
            "remind ", "create ", "add ", "schedule ",
        ]
        guard !actionPrefixes.contains(where: { lower.hasPrefix($0) }) else { return nil }
        let mailMarkers = [
            "письм", "писем", "сообщени", "почт", "e-mail", "email", "mail", "message",
            "nachricht", "e-mail", "post", "courriels", "courriel", "courrier", "lettre", "posta", "messagg", "letter",
            "بريد", "رسالة", "رسائل", "メール", "メッセージ", "手紙", "邮件", "郵件", "电邮", "電郵", "信箱", "消息",
        ]
        let calendarMarkers = [
            "встреч", "мероприяти", "событ", "календар", "meeting", "event", "calendar",
            "termin", "kalender", "besprechung", "ereignis", "rendez-vous", "événement", "evenement", "calendrier", "réunion", "reunion",
            "appuntament", "event", "calendario", "riunione", "موعد", "اجتماع", "حدث", "تقويم",
            "予定", "会議", "イベント", "カレンダー", "会议", "會議", "约会", "約會", "日程", "事件", "日历", "日曆",
        ]
        let isMail = mailMarkers.contains(where: { lower.contains($0) })
        let isCalendar = calendarMarkers.contains(where: { lower.contains($0) })
        guard isMail || isCalendar else { return nil }
        let questionPrefixes = [
            "сколько ", "какие ", "какая ", "какой ", "когда ", "где ", "есть ", "покажи ", "найди ", "найти ",
            "what ", "when ", "where ", "how many ", "how much ", "show ", "find ", "list ", "are there ",
            "wie viele ", "wie viel ", "wer ", "was ", "wann ", "wo ", "warum ", "welche ", "welcher ", "welches ",
            "combien ", "qui ", "quoi ", "quand ", "où ", "pourquoi ", "comment ", "quelle ", "quelles ", "quel ", "quels ",
            "quanti ", "quante ", "quanto ", "quanta ", "chi ", "cosa ", "quando ", "dove ", "perché ", "come ", "quali ", "quale ",
            "كم ", "من ", "ماذا ", "متى ", "أين ", "لماذا ", "كيف ", "أي ",
            "誰", "何件", "何人", "何個", "何", "いつ", "どこ", "なぜ", "どう", "どの", "どれくらい", "どのくらい",
            "多少", "什么时候", "何时", "谁", "誰", "什么", "什麼", "哪里", "哪裡", "为什么", "為什麼", "如何", "怎么", "怎麼", "哪个", "哪個",
        ]
        let countMarkers = [
            "сколько ", "how many ", "how much ", "wie viele ", "wie viel ", "combien ",
            "quanti ", "quante ", "quanto ", "quanta ", "كم ", "何件", "何人", "何個", "どれくらい", "どのくらい", "多少", "几个", "幾個",
        ]
        let countOnly = countMarkers.contains(where: { lower.contains($0) })
        let singularRecentMarkers = [
            "последнее", "последний", "последняя", "недавнее", "недавний", "недавняя",
            "latest", "last", "newest", "letzte", "letzten", "neueste", "neuesten",
            "dernier", "dernière", "ultimo", "ultima", "آخر", "أحدث", "اخر",
            "最新の", "最新", "最後の", "最後", "最后",
        ]
        let recentMarkers = singularRecentMarkers + [
            "последние", "последних", "недавние", "недавних", "recent", "kürzlich",
            "derniers", "dernières", "récents", "récentes", "ultimi", "ultime", "recenti",
            "最近の", "最近",
        ]
        let hasRecentMarker = recentMarkers.contains(where: { lower.contains($0) })
        let recentMatch = hasRecentMarker ? lower.firstMatch(of: makeRegex(#"[0-9]+"#)) : nil
        let recentNumber = recentMatch.map { String(lower[$0.range]) }
        let defaultRecentLimit = singularRecentMarkers.contains(where: { lower.contains($0) }) ? 1 : 5
        let recentLimit = hasRecentMarker ? (recentNumber.flatMap(Int.init).flatMap { value in
            value > 0 ? min(value, SpotlightMailSource.detailFetchLimit) : nil
        } ?? defaultRecentLimit) : nil
        let dayAfterMarkers = ["послезавтра", "day after tomorrow", "übermorgen", "après-demain", "dopodomani", "بعد غد", "明後日", "后天", "後天"]
        let tomorrowMarkers = ["завтра", "tomorrow", "morgen", "demain", "domani", "غدا", "غداً", "明日", "明天"]
        let todayMarkers = ["сегодня", "today", "heute", "aujourd'hui", "aujourd’hui", "oggi", "اليوم", "今日", "今天"]
        let yesterdayMarkers = ["вчера", "yesterday", "gestern", "hier", "ieri", "أمس", "امس", "昨日", "昨天", "昨日"]
        let currentWeekMarkers = [
            "на этой неделе", "за эту неделю", "на текущей неделе", "за текущую неделю",
            "this week", "diese woche", "in dieser woche", "cette semaine", "questa settimana",
            "هذا الأسبوع", "هذا الاسبوع", "今週", "本周", "本週", "这周", "這週",
        ]
        let previousWeekMarkers = [
            "на прошлой неделе", "за прошлую неделю", "last week", "letzte woche", "letzten woche",
            "semaine dernière", "la semaine dernière", "settimana scorsa", "la settimana scorsa",
            "الأسبوع الماضي", "الاسبوع الماضي", "先週", "上周", "上週",
        ]
        let rollingWeekMarkers = [
            "за последнюю неделю", "за последние 7 дней", "за последние семь дней", "за неделю",
            "past week", "last 7 days", "in the last 7 days", "past 7 days", "letzten 7 tage", "letzte 7 tage",
            "7 derniers jours", "derniers 7 jours", "ultimi 7 giorni", "آخر 7 أيام", "اخر 7 ايام",
            "過去7日間", "過去７日間", "最近7天", "最近七天", "过去7天", "過去7天",
        ]
        let calendar = Calendar.current
        let currentWeekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start
        let date: Date?
        let endDate: Date?
        if currentWeekMarkers.contains(where: { lower.contains($0) }) {
            date = currentWeekStart
            endDate = currentWeekStart == nil ? nil : now
        } else if previousWeekMarkers.contains(where: { lower.contains($0) }),
            let currentStart = currentWeekStart,
            let previousStart = calendar.date(byAdding: .weekOfYear, value: -1, to: currentStart),
            let previousEnd = calendar.date(byAdding: .day, value: -1, to: currentStart)
        {
            date = previousStart
            endDate = previousEnd
        } else if rollingWeekMarkers.contains(where: { lower.contains($0) }) {
            date = calendar.date(byAdding: .day, value: -6, to: now)
            endDate = date == nil ? nil : now
        } else if dayAfterMarkers.contains(where: { lower.contains($0) }) {
            date = calendar.date(byAdding: .day, value: 2, to: now)
            endDate = nil
        } else if tomorrowMarkers.contains(where: { lower.contains($0) }) {
            date = calendar.date(byAdding: .day, value: 1, to: now)
            endDate = nil
        } else if yesterdayMarkers.contains(where: { lower.contains($0) }) {
            date = calendar.date(byAdding: .day, value: -1, to: now)
            endDate = nil
        } else if todayMarkers.contains(where: { lower.contains($0) }) {
            date = now
            endDate = nil
        } else {
            date = nil
            endDate = nil
        }
        let domainMarkers = isMail ? mailMarkers : calendarMarkers
        var query = trimmed
        for prefix in questionPrefixes.sorted(by: { $0.count > $1.count }) where query.lowercased().hasPrefix(prefix) {
            query = String(query.dropFirst(prefix.count))
            break
        }
        let dateMarkers = dayAfterMarkers + tomorrowMarkers + todayMarkers + yesterdayMarkers
            + currentWeekMarkers + previousWeekMarkers + rollingWeekMarkers
        for marker in dateMarkers.sorted(by: { $0.count > $1.count }) {
            query = query.replacingOccurrences(of: marker, with: " ", options: .caseInsensitive)
        }
        for marker in domainMarkers.sorted(by: { $0.count > $1.count }) {
            query = query.replacingOccurrences(of: marker, with: " ", options: .caseInsensitive)
        }
        if hasRecentMarker {
            for marker in recentMarkers.sorted(by: { $0.count > $1.count }) {
                query = query.replacingOccurrences(of: marker, with: " ", options: .caseInsensitive)
            }
            if let recentNumber, let range = query.range(of: recentNumber) {
                query.removeSubrange(range)
            }
        }
        query = SpotlightFormatting.collapseWhitespace(query)
        let connectors: Set<String> = [
            "у", "меня", "мне", "мои", "моих", "в", "во", "на", "по", "с", "со", "от", "до", "для", "о", "об",
            "а", "и", "ы", "е", "я",
            "my", "me", "in", "on", "at", "from", "for", "about", "to", "of",
            "an", "am", "um", "von", "für", "über", "zu", "bei", "mein", "meine", "meinen", "mir",
            "dans", "le", "la", "les", "de", "du", "des", "à", "au", "aux", "pour", "avec", "par", "mon", "ma", "mes", "moi",
            "il", "lo", "i", "gli", "di", "del", "della", "dei", "al", "alla", "con", "da", "mio", "mia", "mi",
            "في", "من", "عن", "إلى", "الى", "مع", "لي",
        ]
        var words = query.split(separator: " ").map(String.init)
        while let first = words.first, connectors.contains(first.lowercased()) { words.removeFirst() }
        while let last = words.last, connectors.contains(last.lowercased()) { words.removeLast() }
        query = words.joined(separator: " ").trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "?")))
        let filterMarkers = ["от ", "from ", "von ", "de ", "da ", "来自", "來自", "から"]
        if countOnly, !filterMarkers.contains(where: { lower.contains($0) }) { query = "" }
        if isMail {
            return .mailSearch(
                query: query, date: date, endDate: endDate,
                countOnly: countOnly, limit: countOnly ? nil : recentLimit
            )
        }
        return .calendarSearch(query: query, date: date, countOnly: countOnly)
    }

    static func webSearchRequest(_ text: String) -> SpotlightIntent? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return nil }
        let lower = trimmed.lowercased()
        let prefixes = [
            "сколько ", "кто ", "что ", "когда ", "где ", "почему ", "как ", "какой ", "какая ", "какие ",
            "чей ", "чья ", "чьи ", "во сколько ", "what ", "who ", "how ", "when ", "where ", "why ", "which ",
            "wie ", "wer ", "was ", "wann ", "wo ", "warum ", "welche ", "welcher ", "welches ",
            "combien ", "qui ", "quoi ", "quand ", "où ", "pourquoi ", "comment ", "quel ", "quelle ", "quels ", "quelles ",
            "quanti ", "quante ", "quanto ", "quanta ", "chi ", "cosa ", "quando ", "dove ", "perché ", "come ", "quale ", "quali ",
            "كم ", "من ", "ماذا ", "متى ", "أين ", "لماذا ", "كيف ", "أي ",
            "誰", "何", "いつ", "どこ", "なぜ", "どう", "どの", "多少", "什么时候", "何时", "谁", "誰", "什么", "什麼", "哪里", "哪裡", "为什么", "為什麼", "如何", "怎么", "怎麼", "哪个", "哪個",
        ]
        guard trimmed.hasSuffix("?") || trimmed.hasSuffix("？") || prefixes.contains(where: { lower.hasPrefix($0) }) else { return nil }
        return .webSearch(trimmed)
    }

    private static func daysFromPattern(_ text: String) -> String? {
        guard let match = text.wholeMatch(of: daysFromPatternRegex),
            let count = Int(match.output[1].substring ?? ""),
            let date = Calendar.current.date(byAdding: .day, value: count, to: .now)
        else { return nil }
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private static func daysUntilPattern(_ text: String) -> String? {
        guard let match = text.wholeMatch(of: daysUntilPatternRegex),
            let name = match.output[1].substring
        else { return nil }
        let holidays: [String: (Int, Int)] = [
            "нового года": (1, 1), "новый год": (1, 1), "new year": (1, 1),
            "рождества": (12, 25), "christmas": (12, 25),
            "8 марта": (3, 8), "9 мая": (5, 9), "23 февраля": (2, 23),
        ]
        guard let (month, day) = holidays[name.lowercased()] else { return nil }
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year], from: .now)
        components.month = month
        components.day = day
        guard var target = calendar.date(from: components) else { return nil }
        if target < .now, let nextYear = calendar.date(byAdding: .year, value: 1, to: target) { target = nextYear }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: target)).day ?? 0
        return String(format: localizedString("%lld days"), days)
    }

    private static func weekdayOfDate(_ text: String) -> String? {
        guard let match = text.wholeMatch(of: weekdayPatternRegex),
            let dateText = match.output[1].substring.map(String.init)
        else { return nil }
        let candidates: [(String, String, Bool)] = [
            ("d MMMM yyyy", "ru_RU", false), ("d MMMM", "ru_RU", true),
            ("d.MM.yyyy", "en_US_POSIX", false), ("yyyy-MM-dd", "en_US_POSIX", false), ("d MMM yyyy", "en_US_POSIX", false),
            ("d MMMM yyyy", "en_US_POSIX", false), ("MMMM d, yyyy", "en_US_POSIX", false), ("MMMM d", "en_US_POSIX", true),
        ]
        let calendar = Calendar.current
        for (format, localeID, adjustYear) in candidates {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: localeID)
            formatter.dateFormat = format
            formatter.isLenient = false
            guard let parsed = formatter.date(from: dateText) else { continue }
            var date = parsed
            if adjustYear {
                var comps = calendar.dateComponents([.month, .day], from: parsed)
                comps.year = calendar.component(.year, from: .now)
                if let candidate = calendar.date(from: comps) {
                    if calendar.startOfDay(for: candidate) < calendar.startOfDay(for: .now) { comps.year! += 1 }
                    if let adjusted = calendar.date(from: comps) { date = adjusted }
                }
            }
            let out = DateFormatter()
            out.locale = .current
            out.dateStyle = .full
            out.timeStyle = .none
            return out.string(from: date)
        }
        return nil
    }

    private static func timerPattern(_ text: String) -> Double? {
        guard let match = text.wholeMatch(of: timerPatternRegex),
            let numberText = match.output[1].substring,
            let value = Double(numberText.replacingOccurrences(of: ",", with: ".")),
            let unit = match.output[2].substring?.lowercased()
        else { return nil }
        let isHour = unit.hasPrefix("час") || unit == "ч" || unit.hasPrefix("hour") || unit == "h"
        let minutes = isHour ? value * 60 : value
        guard minutes > 0, minutes <= 43_200 else { return nil }
        return minutes
    }

    // Files, websites, system settings

    private static let systemSettingsPanes: [String: String] = [
        "wifi": "x-apple.systempreferences:com.apple.wifi-settings-extension",
        "wi-fi": "x-apple.systempreferences:com.apple.wifi-settings-extension",
        "вайфай": "x-apple.systempreferences:com.apple.wifi-settings-extension",
        "bluetooth": "x-apple.systempreferences:com.apple.BluetoothSettings",
        "блютуз": "x-apple.systempreferences:com.apple.BluetoothSettings",
        "дисплей": "x-apple.systempreferences:com.apple.Displays-Settings.extension",
        "display": "x-apple.systempreferences:com.apple.Displays-Settings.extension",
        "звук": "x-apple.systempreferences:com.apple.Sound-Settings.extension",
        "sound": "x-apple.systempreferences:com.apple.Sound-Settings.extension",
        "батарея": "x-apple.systempreferences:com.apple.Battery-Settings.extension",
        "battery": "x-apple.systempreferences:com.apple.Battery-Settings.extension",
        "обои": "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension",
        "wallpaper": "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension",
        "уведомления": "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
        "notifications": "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
        "сеть": "x-apple.systempreferences:com.apple.Network-Settings.extension",
        "network": "x-apple.systempreferences:com.apple.Network-Settings.extension",
        "принтеры": "x-apple.systempreferences:com.apple.Print-Scan-Settings.extension",
        "printers": "x-apple.systempreferences:com.apple.Print-Scan-Settings.extension",
        "клавиатура": "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
        "keyboard": "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
        "трекпад": "x-apple.systempreferences:com.apple.Trackpad-Settings.extension",
        "trackpad": "x-apple.systempreferences:com.apple.Trackpad-Settings.extension",
        "мышь": "x-apple.systempreferences:com.apple.Mouse-Settings.extension",
        "mouse": "x-apple.systempreferences:com.apple.Mouse-Settings.extension",
        "язык": "x-apple.systempreferences:com.apple.Localization-Settings.extension",
        "language": "x-apple.systempreferences:com.apple.Localization-Settings.extension",
        "дата": "x-apple.systempreferences:com.apple.Date-Time-Settings.extension",
        "date": "x-apple.systempreferences:com.apple.Date-Time-Settings.extension",
        "время": "x-apple.systempreferences:com.apple.Date-Time-Settings.extension",
        "пользователи": "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension",
        "users": "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension",
        "конфиденциальность": "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
        "privacy": "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
        "безопасность": "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
        "security": "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
        "экран": "x-apple.systempreferences:com.apple.Displays-Settings.extension",
        "screen": "x-apple.systempreferences:com.apple.Displays-Settings.extension",
    ]

    static func fileRequest(_ text: String) -> SpotlightIntent? {
        let lower = text.lowercased()
        for prefix in ["открыть настройки ", "открой настройки ", "open settings ", "настройки ", "settings "] {
            if lower.hasPrefix(prefix) {
                let name = String(lower.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if let url = systemSettingsPanes[name] { return .openSystemSettings(url) }
                return nil
            }
        }
        for prefix in ["открыть сайт ", "открой сайт ", "сайт "] {
            if lower.hasPrefix(prefix) {
                let url = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if url.contains(".") && !url.contains(" ") { return .openWebsite(url) }
                return nil
            }
        }
        for prefix in ["найти ", "найди ", "find ", "search ", "поиск "] {
            if lower.hasPrefix(prefix) {
                let query = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                return query.count >= 2 ? .fileSearch(query) : nil
            }
        }
        for prefix in ["открыть ", "открой ", "open ", "перейти на ", "go to "] {
            if lower.hasPrefix(prefix) {
                let url = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if url.contains(".") && !url.contains(" ") { return .openWebsite(url) }
            }
        }
        return nil
    }

    // Actions: notes, events, reminders, clipboard, system commands

    static func actionRequest(_ text: String) -> SpotlightIntent? {
        if let note = parseNote(text) { return note }
        if let event = parseEvent(text) { return event }
        let lower = text.lowercased()
        for prefix in ["копировать ", "скопировать ", "скопируй ", "copy "] {
            if lower.hasPrefix(prefix) {
                let payload = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                return payload.isEmpty ? nil : .copyText(payload)
            }
        }
        if let reminder = parseReminder(text) { return reminder }
        if let command = systemCommand(lower) { return command }
        return nil
    }

    private static func systemCommand(_ text: String) -> SpotlightIntent? {
        let commands: [String: String] = [
            "выключить": "shutdown", "shut down": "shutdown", "shutdown": "shutdown",
            "перезагрузить": "restart", "перезагрузка": "restart", "restart": "restart", "reboot": "restart",
            "спящий режим": "sleep", "сон": "sleep", "sleep": "sleep",
            "заблокировать": "lock", "заблокировать экран": "lock", "lock": "lock", "lock screen": "lock",
        ]
        if let action = commands[text] { return .systemCommand(action) }
        let volumePattern = #"^(?:громкость|volume)\s+([0-9]{1,3})$"#
        if let match = text.wholeMatch(of: try! Regex(volumePattern)),
            let level = Int(match.output[1].substring ?? ""), (0...100).contains(level)
        {
            return .systemCommand("volume:\(level)")
        }
        if ["громкость вверх", "volume up", "громче"].contains(text) { return .systemCommand("volume:up") }
        if ["громкость вниз", "volume down", "тише"].contains(text) { return .systemCommand("volume:down") }
        if ["выключить звук", "mute", "без звука"].contains(text) { return .systemCommand("mute") }
        return nil
    }

    // Percentages, math, applications, currencies

    nonisolated(unsafe) private static let percentOfRegex = makeRegex(#"^([0-9]+(?:[.,][0-9]+)?)\s*%\s*(?:от|of)\s+([0-9]+(?:[.,][0-9]+)?)$"#)
    nonisolated(unsafe) private static let percentChangeRegex = makeRegex(#"^([+-])([0-9]+(?:[.,][0-9]+)?)\s*%\s*(?:к|to|от|of)\s+([0-9]+(?:[.,][0-9]+)?)$"#)
    nonisolated(unsafe) private static let percentOperationRegex = makeRegex(#"^([0-9]+(?:[.,][0-9]+)?)\s*([+-])\s*([0-9]+(?:[.,][0-9]+)?)\s*%$"#)

    static func percentExpression(_ text: String) -> (expression: String, display: String)? {
        let lower = text.lowercased()
        if let match = lower.wholeMatch(of: percentOperationRegex),
            let base = match.output[1].substring, let sign = match.output[2].substring,
            let percent = match.output[3].substring
        {
            let b = base.replacingOccurrences(of: ",", with: ".")
            let p = percent.replacingOccurrences(of: ",", with: ".")
            return ("\(b) * (1 \(sign) \(p) / 100)", text)
        }
        if let match = lower.wholeMatch(of: percentOfRegex),
            let percent = match.output[1].substring, let base = match.output[2].substring
        {
            let p = percent.replacingOccurrences(of: ",", with: ".")
            let b = base.replacingOccurrences(of: ",", with: ".")
            return ("\(b) * \(p) / 100", "\(percent)% of \(base)")
        }
        if let match = lower.wholeMatch(of: percentChangeRegex),
            let sign = match.output[1].substring, let percent = match.output[2].substring, let base = match.output[3].substring
        {
            let normalizedPercent = percent.replacingOccurrences(of: ",", with: ".")
            guard let pValue = Double(normalizedPercent) else { return nil }
            let p = pValue / 100
            let multiplier = sign == "+" ? 1 + p : 1 - p
            let b = base.replacingOccurrences(of: ",", with: ".")
            return ("\(b) * \(multiplier)", "\(sign)\(percent)% of \(base)")
        }
        return nil
    }

    static func applicationQuery(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, !trimmed.contains(where: \.isNumber), !trimmed.contains("\n") else { return nil }
        let words = trimmed.split(separator: " ")
        let launchWords: Set<String> = [
            "open", "launch", "start", "открой", "откройте", "запусти", "запустите", "старт", "открыть", "запустить",
        ]
        if words.count >= 2, launchWords.contains(words[0].lowercased()) {
            let name = words.dropFirst().joined(separator: " ")
            return name.count >= 2 ? name : nil
        }
        return words.count == 1 ? trimmed : nil
    }

    static func mathExpression(_ text: String) -> String? {
        guard text.count <= 160 else { return nil }
        let expression = normalizedMathExpression(text)
        let lower = expression.lowercased()
        let hasFunction = lower.range(
            of: #"(?:sqrt|cbrt|sin|cos|tan|asin|acos|atan|sinh|cosh|tanh|ln|log2|log|exp|abs|floor|ceil|round|min|max|pow|atan2|hypot)\s*\("#,
            options: .regularExpression
        ) != nil
        guard expression.contains(where: { "+-*/**%!".contains($0) }) || hasFunction else { return nil }
        guard SpotlightMathEvaluator.evaluate(expression) != nil else { return nil }
        return expression
    }

    private static func normalizedMathExpression(_ text: String) -> String {
        let characters = Array(text)
        let functions: Set<String> = [
            "sqrt", "cbrt", "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh",
            "ln", "log", "log2", "exp", "abs", "floor", "ceil", "round", "min", "max", "pow", "atan2", "hypot",
            "корень",
        ]
        var decimalNormalized = ""
        var functionParentheses: [Bool] = []
        for index in characters.indices {
            let character = characters[index]
            if character == "(" {
                let name = String(decimalNormalized.reversed().prefix(while: { $0.isLetter }).reversed()).lowercased()
                functionParentheses.append(functions.contains(name))
            } else if character == ")", !functionParentheses.isEmpty {
                functionParentheses.removeLast()
            }
            if character == ",", functionParentheses.last != true, index > 0, index + 1 < characters.count,
                characters[index - 1].isNumber, characters[index + 1].isNumber
            {
                decimalNormalized.append(".")
            } else {
                decimalNormalized.append(character)
            }
        }
        return decimalNormalized
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "π", with: "pi")
            .replacingOccurrences(of: "√", with: "sqrt")
            .replacingOccurrences(of: "корень", with: "sqrt", options: .caseInsensitive)
            .replacingOccurrences(of: "%", with: "/100")
            .replacingOccurrences(of: "^", with: "**")
    }

    static func evaluate(_ expression: String) -> String? {
        guard let normalized = mathExpression(expression),
            let number = SpotlightMathEvaluator.evaluate(normalized)
        else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 10
        formatter.locale = .current
        return formatter.string(from: NSNumber(value: number)) ?? String(number)
    }

    private static let currencyToken = "(?:[a-z]{3}|dollars?|euros?|pounds?|yuan|yens?|руб(?:ль|ля|лей)?|доллар(?:а|ов|ы)?|долл?|бакс(?:ов)?|евро|фунт(?:а|ов)?|юан(?:ь|я|ей)?|иен(?:а|ы|ов)?|йен(?:а|ы|ов)?|[$€£₽¥])"

    nonisolated(unsafe) private static let currencyPattern = makeRegex(
        "(?i)^([0-9]+(?:[.,][0-9]+)?)\\s*(\(currencyToken))(?:\\s+(?:in|to|в)\\s*(\(currencyToken)))?$"
    )

    private static let numberWordValues: [String: Double] = [
        // Russian
        "ноль": 0, "один": 1, "одна": 1, "два": 2, "три": 3, "четыре": 4, "пять": 5,
        "шесть": 6, "семь": 7, "восемь": 8, "девять": 9, "десять": 10, "одиннадцать": 11,
        "двенадцать": 12, "тринадцать": 13, "четырнадцать": 14, "пятнадцать": 15,
        "шестнадцать": 16, "семнадцать": 17, "восемнадцать": 18, "девятнадцать": 19,
        "двадцать": 20, "тридцать": 30, "сорок": 40, "пятьдесят": 50, "шестьдесят": 60,
        "семьдесят": 70, "восемьдесят": 80, "девяносто": 90, "сто": 100, "двести": 200,
        "триста": 300, "четыреста": 400, "пятьсот": 500, "шестьсот": 600, "семьсот": 700,
        "восемьсот": 800, "девятьсот": 900,
        "тысяча": 1_000, "тысячи": 1_000, "тысяч": 1_000,
        "миллион": 1_000_000, "миллиона": 1_000_000, "миллионов": 1_000_000,
        "миллиард": 1_000_000_000, "миллиарда": 1_000_000_000, "миллиардов": 1_000_000_000,
        // English
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
        "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
        "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40,
        "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
        "hundred": 100, "thousand": 1_000, "billion": 1_000_000_000,
        // Shared million/billion-scale words
        "million": 1_000_000, "millions": 1_000_000, "milliard": 1_000_000_000,
        "milliards": 1_000_000_000,
        // German
        "ein": 1, "eins": 1, "eine": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5,
        "funf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10,
        "elf": 11, "zwölf": 12, "zwolf": 12, "dreizehn": 13, "vierzehn": 14,
        "fünfzehn": 15, "sechzehn": 16, "siebzehn": 17, "achtzehn": 18,
        "neunzehn": 19, "zwanzig": 20, "dreißig": 30, "vierzig": 40, "fünfzig": 50,
        "sechzig": 60, "siebzig": 70, "achtzig": 80, "neunzig": 90,
        "milliarde": 1_000_000_000, "milliarden": 1_000_000_000,
        // French; "six" is shared with English and stays in the English block
        "un": 1, "une": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5,
        "sept": 7, "huit": 8, "neuf": 9, "dix": 10, "onze": 11, "douze": 12,
        "treize": 13, "quatorze": 14, "quinze": 15, "seize": 16, "vingt": 20,
        "trente": 30, "quarante": 40, "cinquante": 50, "soixante": 60, "cent": 100,
        "mille": 1_000,
        // Italian
        "uno": 1, "due": 2, "tre": 3, "quattro": 4, "cinque": 5, "sei": 6,
        "sette": 7, "otto": 8, "nove": 9, "dieci": 10, "undici": 11, "dodici": 12,
        "tredici": 13, "quattordici": 14, "quindici": 15, "sedici": 16,
        "diciassette": 17, "diciotto": 18, "diciannove": 19, "venti": 20,
        "trenta": 30, "quaranta": 40, "cinquanta": 50, "sessanta": 60,
        "settanta": 70, "ottanta": 80, "novanta": 90, "cento": 100,
        "milione": 1_000_000, "milioni": 1_000_000, "miliardo": 1_000_000_000,
        "miliardi": 1_000_000_000,
        // Arabic, base forms; a leading conjunction "و" is stripped before lookup
        "واحد": 1, "احد": 1, "اثنان": 2, "اثنين": 2, "اثني": 2, "اثنتا": 2,
        "ثلاثة": 3, "ثلاث": 3, "أربعة": 4, "اربعة": 4, "خمسة": 5, "خمسه": 5,
        "ستة": 6, "سته": 6, "سبعة": 7, "سبعه": 7, "ثمانية": 8, "ثمانيه": 8,
        "تسعة": 9, "تسعه": 9, "عشرة": 10, "عشر": 10, "عشرون": 20, "ثلاثون": 30,
        "أربعون": 40, "اربعون": 40, "خمسون": 50, "ستون": 60, "سبعون": 70,
        "ثمانون": 80, "تسعون": 90, "مئة": 100, "مائة": 100, "ألف": 1_000,
        "الف": 1_000, "آلاف": 1_000, "مليون": 1_000_000, "ملايين": 1_000_000,
        "مليار": 1_000_000_000, "مليارات": 1_000_000_000,
        // Arabic teens as two-word combinations
        "أحد عشر": 11, "احد عشر": 11, "احدى عشر": 11, "اثني عشر": 12,
        "اثنتا عشر": 12, "ثلاثة عشر": 13, "ثلاث عشر": 13, "أربعة عشر": 14,
        "اربعة عشر": 14, "خمسة عشر": 15, "خمسه عشر": 15, "ستة عشر": 16,
        "سته عشر": 16, "سبعة عشر": 17, "سبعه عشر": 17, "ثمانية عشر": 18,
        "ثمانيه عشر": 18, "تسعة عشر": 19, "تسعه عشر": 19,
    ]

    private static let italianHundreds: [String: Double] = [
        "due": 2, "tre": 3, "quattro": 4, "cinque": 5, "sei": 6, "sette": 7,
        "otto": 8, "nove": 9,
    ]

    private static let italianFusedTensUnits: [String: Double] = {
        let tens: [(String, Double)] = [
            ("venti", 20), ("trenta", 30), ("quaranta", 40), ("cinquanta", 50),
            ("sessanta", 60), ("settanta", 70), ("ottanta", 80), ("novanta", 90),
        ]
        let units: [(String, Double)] = [
            ("uno", 1), ("due", 2), ("tre", 3), ("quattro", 4), ("cinque", 5),
            ("sei", 6), ("sette", 7), ("otto", 8), ("nove", 9),
        ]
        var result: [String: Double] = [:]
        for (tensWord, tensValue) in tens {
            for (unit, unitValue) in units {
                result[tensWord + unit] = tensValue + unitValue
                if let first = unit.first, "aeiou".contains(first) {
                    result[String(tensWord.dropLast()) + unit] = tensValue + unitValue
                }
            }
        }
        return result
    }()

    private static let cjkDigits: [Character: Double] = [
        "零": 0, "〇": 0, "一": 1, "二": 2, "三": 3, "四": 4, "五": 5,
        "六": 6, "七": 7, "八": 8, "九": 9,
    ]

    private static let cjkScales: [Character: Double] = [
        "十": 10, "百": 100, "千": 1_000, "万": 10_000, "萬": 10_000,
        "亿": 100_000_000, "億": 100_000_000,
    ]

    private static func tokenNumber(_ token: String) -> Double? {
        if let value = numberWordValues[token] { return value }
        if token.contains(where: { cjkDigits[$0] != nil || cjkScales[$0] != nil }) {
            return cjkNumber(token)
        }
        if let value = germanNumber(token) { return value }
        if let value = italianNumber(token) { return value }
        if token.contains("-"), let value = frenchNumber(token) { return value }
        return nil
    }

    private static func germanNumber(_ token: String) -> Double? {
        func parse(_ text: String) -> Double? {
            if text.isEmpty { return 0 }
            if let range = text.range(of: "tausend", options: .backwards) {
                let left = String(text[text.startIndex..<range.lowerBound])
                let right = String(text[range.upperBound...])
                guard let leftValue = parse(left.isEmpty ? "eins" : left),
                    let rightValue = parse(right)
                else { return nil }
                return leftValue * 1_000 + rightValue
            }
            if let range = text.range(of: "hundert", options: .backwards) {
                let left = String(text[text.startIndex..<range.lowerBound])
                let right = String(text[range.upperBound...])
                guard let leftValue = left.isEmpty ? 1.0 : parse(left),
                    let rightValue = parse(right)
                else { return nil }
                return leftValue * 100 + rightValue
            }
            if text.contains("und"), let range = text.range(of: "und", options: .backwards) {
                let left = String(text[text.startIndex..<range.lowerBound])
                let right = String(text[range.upperBound...])
                guard let leftValue = numberWordValues[left], leftValue > 0, leftValue < 10,
                    let rightValue = numberWordValues[right], rightValue >= 20, rightValue < 100
                else { return nil }
                return leftValue + rightValue
            }
            return numberWordValues[text]
        }
        return parse(token)
    }

    private static func italianNumber(_ token: String) -> Double? {
        if token.hasSuffix("cento"), token != "cento" {
            let prefix = String(token.dropLast("cento".count))
            guard let multiplier = italianHundreds[prefix] else { return nil }
            return multiplier * 100
        }
        if token.hasSuffix("mila"), token != "mila" {
            let prefix = String(token.dropLast("mila".count))
            guard let multiplier = italianHundreds[prefix], multiplier < 1_000 else { return nil }
            return multiplier * 1_000
        }
        if let value = italianFusedTensUnits[token] { return value }
        return numberWordValues[token]
    }

    private static func frenchNumber(_ token: String) -> Double? {
        var total = 0.0
        var current = 0.0
        var seen = false
        for part in token.split(separator: "-") {
            let word = String(part)
            if word == "et" { continue }
            guard let value = numberWordValues[word] else { return nil }
            seen = true
            if value == 20 {
                current = current >= 1 && current <= 4 ? current * 20 : current + 20
            } else if value >= 1_000 {
                current = (current == 0 ? 1 : current) * value
                total += current
                current = 0
            } else if value == 100 {
                current = current == 0 ? 100 : current * 100
            } else {
                current += value
            }
        }
        return seen ? total + current : nil
    }

    private static func cjkNumber(_ token: String) -> Double? {
        var total = 0.0
        var section = 0.0
        var digit = -1.0
        for character in token {
            if let value = cjkDigits[character] {
                digit = value
                continue
            }
            guard let scale = cjkScales[character] else { return nil }
            if scale >= 10_000 {
                total += (section + max(digit, 0)) * scale
                section = 0
                digit = -1
            } else {
                section += (digit < 0 ? 1 : digit) * scale
                digit = -1
            }
        }
        return total + section + max(digit, 0)
    }

    static func numberWordsToDigits(_ text: String) -> String {
        let tokens = text.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return text }
        var index = 0
        var total = 0.0
        var current = 0.0
        var seen = false
        while index < tokens.count {
            var token = tokens[index].lowercased()
                .trimmingCharacters(in: .punctuationCharacters)
            if token == "et" {
                index += 1
                continue
            }
            if token.hasPrefix("و"), token.count > 1 {
                token = String(token.dropFirst())
            }
            var value: Double?
            var consumed = 1
            if index + 1 < tokens.count {
                let next = tokens[index + 1].lowercased()
                    .trimmingCharacters(in: .punctuationCharacters)
                value = numberWordValues[token + " " + next]
                if value != nil { consumed = 2 }
            }
            if value == nil {
                value = tokenNumber(token)
            }
            guard let resolved = value else { break }
            seen = true
            if resolved >= 1_000 {
                current = (current == 0 ? 1 : current) * resolved
                total += current
                current = 0
            } else if resolved >= 100 {
                current = current == 0 ? resolved : current * resolved
            } else {
                current += resolved
            }
            index += consumed
        }
        guard seen else { return text }
        let amount = total + current
        guard amount.isFinite else { return text }
        let amountText = amount == amount.rounded()
            ? String(format: "%.0f", amount) : String(amount)
        return (([amountText] + tokens[index...]).joined(separator: " "))
    }

    static func conversion(_ text: String, target: String) -> SpotlightIntent? {
        guard let match = numberWordsToDigits(text).wholeMatch(of: currencyPattern),
            let amountText = match.output[1].substring,
            let amount = Double(amountText.replacingOccurrences(of: ",", with: ".")),
            let sourceText = match.output[2].substring
        else { return nil }
        let from = currencyCode(String(sourceText))
        let to = match.output[3].substring.map { currencyCode(String($0)) } ?? target.uppercased()
        guard from != to else { return nil }
        return .conversion(amount: amount, from: from, to: to)
    }

    private static func currencyCode(_ code: String) -> String {
        let upper = code.uppercased()
        return codeAliases[upper] ?? upper
    }
}


// Flexible note, event and reminder parsing

extension SpotlightInterpreter {
    private struct TimingExtraction {
        var isAllDay = false
        var hasExplicitDate = false
        var anchorDate: Date?
        var relativeDate: Date?
        var relativeIsClockOffset = false
        var startHour: Int?
        var startMinute = 0
        var endHour: Int?
        var endMinute = 0
        var durationMinutes: Double?
        var foundAnything = false

        var hasDateOrTime: Bool {
            relativeDate != nil || anchorDate != nil || startHour != nil
        }
    }

    nonisolated(unsafe) private static let notePrefixRegexes: [Regex<AnyRegexOutput>] = [
        makeRegex(#"(?i)^\s*(?:сделай|сделать|создай|создать|добавь|добавить)\s+(?:новую\s+|быструю\s+)?заметку(?:\s+новую)?\b"#),
        makeRegex(#"(?i)^\s*(?:новая\s+заметка)\b"#),
        makeRegex(#"(?i)^\s*заметк[уа]\s+(?:создай|сделай|добавь)\b"#),
        makeRegex(#"(?i)^\s*(?:make|create|add|write)\s+(?:a\s+|an\s+)?(?:new\s+)?note\b"#),
        makeRegex(#"(?i)^\s*new\s+note\b"#),
    ]
    nonisolated(unsafe) private static let noteBareLabelRegex = makeRegex(#"(?i)^\s*(?:заметка|note)\s*[:—–]\s*"#)
    nonisolated(unsafe) private static let noteLabelPrefixRegex = makeRegex(#"(?i)^(?:заголовок|title)\s*:\s*"#)

    nonisolated(unsafe) private static let eventPrefixRegexes: [Regex<AnyRegexOutput>] = [
        makeRegex(#"(?i)^\s*(?:создай|создать|добавь|добавить|сделай|сделать)\s+(?:новое\s+|новая\s+|новый\s+)?(?:событие|встречу|мероприятие)\b"#),
        makeRegex(#"(?i)^\s*(?:новое\s+(?:событие|мероприятие)|новая\s+встреча)\b"#),
        makeRegex(#"(?i)^\s*(?:(?:добавь|добавить|создай|создать|запиши)\s+в\s+календарь|в\s+календарь\s+(?:добавь|создай|запиши))\b"#),
        makeRegex(#"(?i)^\s*(?:запланируй|запланировать)\b"#),
        makeRegex(#"(?i)^\s*(?:событие|встреча)\s+(?:создай|добавь|сделай)\b"#),
        makeRegex(#"(?i)^\s*(?:(?:create|add|make)\s+(?:a\s+|an\s+)?(?:new\s+)?(?:calendar\s+)?(?:event|meeting|appointment)|new\s+(?:calendar\s+)?(?:event|meeting|appointment)|add\s+(?:it\s+)?to\s+(?:my\s+)?calendar)\b"#),
        makeRegex(#"(?i)^\s*schedule\b"#),
        makeRegex(#"(?i)^\s*(?:событие|встреча|event|meeting)\s*[:—–]\s*"#),
    ]

    nonisolated(unsafe) private static let eventCalendarSuffixRegexes: [Regex<AnyRegexOutput>] = [
        makeRegex(#"(?i)\s+(?:в\s+календар(?:ь|е)|calendar)\s+["«]?(.+?)["»]?\s*$"#),
        makeRegex(#"(?i)\s+on\s+["«]?(.+?)["»]?\s+calendar\s*$"#),
    ]

    nonisolated(unsafe) private static let reminderPrefixRegexes: [Regex<AnyRegexOutput>] = [
        makeRegex(#"(?i)^\s*(?:напомни|напомните|напомнить)\b(?:\s+мне\b)?"#),
        makeRegex(#"(?i)^\s*(?:создай|создать|добавь|добавить)\s+(?:новое\s+)?напоминание\b"#),
        makeRegex(#"(?i)^\s*(?:добавь|добавить)\s+(?:в\s+(?:напоминание|напоминания|список\s+напоминаний)|задачу)\b"#),
        makeRegex(#"(?i)^\s*новая\s+задача\b"#),
        makeRegex(#"(?i)^\s*новое\s+напоминание\b"#),
        makeRegex(#"(?i)^\s*напоминание\s+(?:создай|добавь)\b"#),
        makeRegex(#"(?i)^\s*(?:remind\s+me|remind|create\s+(?:a\s+)?reminder|add\s+(?:a\s+)?reminder|new\s+reminder)\b"#),
        makeRegex(#"(?i)^\s*(?:напоминание|reminder)\s*[:—–]\s*"#),
    ]

    static func parseNote(_ text: String) -> SpotlightIntent? {
        var remainder: String?
        for regex in notePrefixRegexes {
            if let match = text.firstMatch(of: regex), match.range.lowerBound == text.startIndex {
                remainder = String(text[match.range.upperBound...])
                break
            }
        }
        if remainder == nil, let match = text.firstMatch(of: noteBareLabelRegex), match.range.lowerBound == text.startIndex {
            remainder = String(text[match.range.upperBound...])
        }
        guard let rawRemainder = remainder ?? SpotlightLanguageParser.remainder(for: .note, in: text) else { return nil }
        let body = stripLeadingSeparators(rawRemainder)
        guard !body.isEmpty else { return nil }

        let lines = body.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .drop(while: { $0.isEmpty })
        guard !lines.isEmpty else { return nil }

        let title: String
        let noteText: String
        if lines.count > 1 {
            var firstLine = lines[0]
            if firstLine.hasSuffix(":") { firstLine = String(firstLine.dropLast()).trimmingCharacters(in: .whitespaces) }
            let restLines = lines.dropFirst().filter { !$0.isEmpty }.joined(separator: "\n")
            title = firstLine
            noteText = restLines
        } else {
            var line = lines[0]
            if let labelMatch = line.firstMatch(of: noteLabelPrefixRegex), labelMatch.range.lowerBound == line.startIndex {
                line = String(line[labelMatch.range.upperBound...])
            }
            if let split = splitNoteLine(line) {
                title = split.title
                noteText = split.text
            } else {
                return nil
            }
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanText = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return nil }
        return .note(title: cleanTitle, text: cleanText)
    }

    private static func splitNoteLine(_ line: String) -> (title: String, text: String)? {
        if let colon = line.firstIndex(of: ":") {
            let before = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let after = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if !before.isEmpty, !after.isEmpty { return (before, after) }
        }
        var best: Range<String.Index>?
        for separator in [" | ", " — ", " – ", " - ", "; "] {
            if let range = line.range(of: separator) {
                if let current = best {
                    if range.lowerBound < current.lowerBound { best = range }
                } else {
                    best = range
                }
            }
        }
        if let best {
            let before = String(line[..<best.lowerBound]).trimmingCharacters(in: .whitespaces)
            let after = String(line[best.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !before.isEmpty, !after.isEmpty { return (before, after) }
        }
        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : (clean, "")
    }

    static func parseEvent(_ text: String, now: Date = Date()) -> SpotlightIntent? {
        guard let remainder = stripMatchingPrefix(text, regexes: eventPrefixRegexes)
            ?? SpotlightLanguageParser.remainder(for: .event, in: text)
        else { return nil }
        var body = stripLeadingSeparators(remainder)
        guard !body.isEmpty else { return nil }
        var calendarName: String?
        for regex in eventCalendarSuffixRegexes {
            if let match = body.firstMatch(of: regex), let rawName = match.output[1].substring {
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"«»"))
                guard !name.isEmpty else { return nil }
                calendarName = name
                body = String(body[..<match.range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        let (timing, cleanedTitle) = extractTiming(from: body, now: now)
        let title = cleanTitle(cleanedTitle)
        guard !title.isEmpty else { return nil }
        guard let built = buildEventTiming(timing, now: now) else { return nil }
        if let calendarName {
            return .calendarEvent(
                title: title, start: built.start, end: built.end, isAllDay: built.isAllDay, calendarName: calendarName
            )
        }
        return .event(title: title, start: built.start, end: built.end, isAllDay: built.isAllDay)
    }

    static func parseReminder(_ text: String, now: Date = Date()) -> SpotlightIntent? {
        guard let remainder = stripMatchingPrefix(text, regexes: reminderPrefixRegexes)
            ?? SpotlightLanguageParser.remainder(for: .reminder, in: text)
        else { return nil }
        var body = stripLeadingSeparators(remainder)
        let leadingToRegex = makeRegex(#"(?i)^(?:to|чтобы|мне|me)\s+"#)
        if let toMatch = body.firstMatch(of: leadingToRegex), toMatch.range.lowerBound == body.startIndex {
            body = String(body[toMatch.range.upperBound...])
        }
        guard !body.isEmpty else { return nil }
        let (timing, cleanedTitle) = extractTiming(from: body, now: now)
        let title = cleanTitle(cleanedTitle)
        guard !title.isEmpty else { return nil }
        guard let due = buildReminderDue(timing, now: now) else {
            // nil due is valid only when no date/time expression was supplied at all.
            return timing.hasDateOrTime ? nil : .reminder(title: title, due: nil)
        }
        return .reminder(title: title, due: due)
    }

    private static func stripMatchingPrefix(_ text: String, regexes: [Regex<AnyRegexOutput>]) -> String? {
        for regex in regexes {
            if let match = text.firstMatch(of: regex), match.range.lowerBound == text.startIndex {
                return String(text[match.range.upperBound...])
            }
        }
        return nil
    }

    private static func stripLeadingSeparators(_ input: String) -> String {
        var view = Substring(input)
        while let first = view.first {
            if first.isWhitespace || first == ":" || first == "—" || first == "–" {
                view = view.dropFirst()
            } else if first == "-" {
                let next = view.dropFirst().first
                if next == nil || next?.isWhitespace == true { view = view.dropFirst() } else { break }
            } else {
                break
            }
        }
        return String(view)
    }

    private static func removeMatch(_ regex: Regex<AnyRegexOutput>, from working: inout String) -> Regex<AnyRegexOutput>.Match? {
        guard let match = working.firstMatch(of: regex) else { return nil }
        working.replaceSubrange(match.range, with: " ")
        return match
    }

    private static func extractTiming(from text: String, now: Date) -> (TimingExtraction, String) {
        var working = text
        var t = TimingExtraction()
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)

        if removeMatch(makeRegex(#"(?i)\b(?:на\s+)?весь\s+день\b|\ball[- ]day\b"#), from: &working) != nil {
            t.isAllDay = true
            t.foundAnything = true
        }

        let relativeWord = makeRegex(#"(?i)\bчерез\s+(полчаса|полтора\s+часа|час|день|неделю)\b"#)
        let relativeRu = makeRegex(#"(?i)\bчерез\s+(\d+(?:[.,]\d+)?)\s*(секунд\w*|сек|минут\w*|мин|час\w*|ч|дня|дней|день|неделю|недели|недель)\b"#)
        let relativeEn = makeRegex(#"(?i)\bin\s+(\d+(?:\.\d+)?)\s*(seconds?|secs?|minutes?|mins?|hours?|hrs?|days?|weeks?)\b"#)
        if let match = removeMatch(relativeWord, from: &working),
            let word = match.output[1].substring.map({ String($0).lowercased() }) {
            let seconds: TimeInterval = switch word {
            case "полчаса": 1_800
            case "полтора часа": 5_400
            case "час": 3_600
            case "день": 86_400
            default: 604_800
            }
            t.relativeDate = now.addingTimeInterval(seconds)
            t.relativeIsClockOffset = seconds < 86_400
            t.foundAnything = true
        } else if let match = removeMatch(relativeRu, from: &working),
            let numberText = match.output[1].substring,
            let value = Double(numberText.replacingOccurrences(of: ",", with: ".")),
            let unit = match.output[2].substring.map({ String($0).lowercased() }) {
            let multiplier: TimeInterval
            let isClock: Bool
            if unit.hasPrefix("сек") || unit == "сек" { multiplier = 1; isClock = true }
            else if unit.hasPrefix("мин") { multiplier = 60; isClock = true }
            else if unit.hasPrefix("ч") { multiplier = 3_600; isClock = true }
            else if unit.hasPrefix("нед") { multiplier = 604_800; isClock = false }
            else { multiplier = 86_400; isClock = false }
            t.relativeDate = now.addingTimeInterval(value * multiplier)
            t.relativeIsClockOffset = isClock
            t.foundAnything = true
        } else if let match = removeMatch(relativeEn, from: &working),
            let numberText = match.output[1].substring,
            let value = Double(numberText),
            let unit = match.output[2].substring.map({ String($0).lowercased() }) {
            let multiplier: TimeInterval
            let isClock: Bool
            if unit.hasPrefix("s") { multiplier = 1; isClock = true }
            else if unit.hasPrefix("m") { multiplier = 60; isClock = true }
            else if unit.hasPrefix("h") { multiplier = 3_600; isClock = true }
            else if unit.hasPrefix("w") { multiplier = 604_800; isClock = false }
            else { multiplier = 86_400; isClock = false }
            t.relativeDate = now.addingTimeInterval(value * multiplier)
            t.relativeIsClockOffset = isClock
            t.foundAnything = true
        }

        let dayKeywords: [(String, Int)] = [
            (#"(?i)(?:\bв\s+|\bна\s+|\bon\s+)?послезавтра\b|\bday after tomorrow\b"#, 2),
            (#"(?i)(?:\bв\s+|\bна\s+|\bon\s+)?\bзавтра\b|\btomorrow\b"#, 1),
            (#"(?i)(?:\bв\s+|\bна\s+|\bon\s+)?\bсегодня\b|\btoday\b"#, 0),
            (#"(?i)(?:\bв\s+|\bна\s+)?\bвчера\b|\byesterday\b"#, -1),
        ]
        for (pattern, offset) in dayKeywords {
            if removeMatch(makeRegex(pattern), from: &working) != nil {
                t.anchorDate = calendar.date(byAdding: .day, value: offset, to: startOfToday)
                t.hasExplicitDate = true
                t.foundAnything = true
                break
            }
        }

        if t.anchorDate == nil {
            let weekdays: [(String, Int)] = [
                (#"(?i)\b(?:понедельник)\b"#, 2), (#"(?i)\b(?:вторник)\b"#, 3), (#"(?i)\b(?:сред[ауы])\b"#, 4),
                (#"(?i)\b(?:четверг)\b"#, 5), (#"(?i)\b(?:пятниц[ауы])\b"#, 6), (#"(?i)\b(?:суббот[ауы])\b"#, 7),
                (#"(?i)\b(?:воскресень[ея])\b"#, 1),
                (#"(?i)\b(?:monday|mon)\b"#, 2), (#"(?i)\b(?:tuesday|tue)\b"#, 3), (#"(?i)\b(?:wednesday|wed)\b"#, 4),
                (#"(?i)\b(?:thursday|thu)\b"#, 5), (#"(?i)\b(?:friday|fri)\b"#, 6), (#"(?i)\b(?:saturday|sat)\b"#, 7),
                (#"(?i)\b(?:sunday|sun)\b"#, 1),
            ]
            for (pattern, weekdayValue) in weekdays {
                if let match = removeMatch(makeRegex(pattern), from: &working) {
                    _ = match
                    var comps = DateComponents()
                    comps.weekday = weekdayValue
                    let base = startOfToday.addingTimeInterval(-1)
                    t.anchorDate = calendar.nextDate(after: base, matching: comps, matchingPolicy: .nextTime, direction: .forward).map { calendar.startOfDay(for: $0) }
                    t.hasExplicitDate = true
                    t.foundAnything = true
                    break
                }
            }
        }

        if t.anchorDate == nil {
            extractExplicitDate(from: &working, into: &t, now: now, calendar: calendar)
        }

        let timeRangeRu = makeRegex(#"(?i)(?:\bс\s+|\bfrom\s+)(\d{1,2}(?::\d{2})?(?:\s*[ap]m)?|\d{1,2}\s*(?:утра|дня|вечера|ночи))\s*(?:до|to)\s+(\d{1,2}(?::\d{2})?(?:\s*[ap]m)?|\d{1,2}\s*(?:утра|дня|вечера|ночи))"#)
        let timeRangeShort = makeRegex(#"(?i)(\d{1,2}:\d{2})\s*[-–—]\s*(\d{1,2}:\d{2})"#)
        if let match = removeMatch(timeRangeRu, from: &working) {
            if let startText = match.output[1].substring.map(String.init),
                let endText = match.output[2].substring.map(String.init),
                let startClock = parseClock(startText), let endClock = parseClock(endText) {
                t.startHour = startClock.hour; t.startMinute = startClock.minute
                t.endHour = endClock.hour; t.endMinute = endClock.minute
                t.foundAnything = true
            }
        } else if let match = removeMatch(timeRangeShort, from: &working) {
            if let startText = match.output[1].substring.map(String.init),
                let endText = match.output[2].substring.map(String.init),
                let startClock = parseClock(startText), let endClock = parseClock(endText) {
                t.startHour = startClock.hour; t.startMinute = startClock.minute
                t.endHour = endClock.hour; t.endMinute = endClock.minute
                t.foundAnything = true
            }
        }

        let wordDuration = makeRegex(#"(?i)(?:\bна\s+|\bдлительность\s+|\bfor\s+)(полчаса|полтора\s+часа|half\s+an\s+hour)\b"#)
        let prefixedDuration = makeRegex(#"(?i)(?:\bна\s+|\bдлительность\s+|\bfor\s+)(\d+(?:[.,]\d+)?)\s*(минут\w*|мин|час\w*|ч|hours?|hrs?|minutes?|mins?|h|m)\b"#)
        let bareDuration = makeRegex(#"(?i)\b(\d+(?:[.,]\d+)?)\s*(минуты|минут|мин|часов|часа|час|hours|hour|hrs|minutes|minute|mins)\b"#)
        if let match = removeMatch(wordDuration, from: &working),
            let word = match.output[1].substring.map({ String($0).lowercased() }) {
            t.durationMinutes = word.hasPrefix("полтор") ? 90 : 30
            t.foundAnything = true
        } else if let match = removeMatch(prefixedDuration, from: &working) ?? removeMatch(bareDuration, from: &working),
            let numberText = match.output[1].substring,
            let value = Double(numberText.replacingOccurrences(of: ",", with: ".")),
            let unit = match.output[2].substring.map({ String($0).lowercased() }) {
            let isHour = unit.hasPrefix("час") || unit == "ч" || unit.hasPrefix("h")
            let minutes = isHour ? value * 60 : value
            if minutes > 0, minutes <= 43_200 {
                t.durationMinutes = minutes
                t.foundAnything = true
            }
        }

        if t.startHour == nil {
            let dotTime = makeRegex(#"(?i)(?:\bв\s+|\bat\s+)(\d{1,2})\.(\d{2})(?:\s*(am|pm|утра|дня|вечера|ночи))?\b"#)
            let colonTime = makeRegex(#"(?i)(?:\bв\s+|\bat\s+)?(\d{1,2}):(\d{2})(?:\s*(am|pm|утра|дня|вечера|ночи))?|(\d{1,2})\s*(am|pm)\b|(\d{1,2})\s*(утра|дня|вечера|ночи)\b"#)
            let hourTime = makeRegex(#"(?i)(?:\bв\s+|\bat\s+)(\d{1,2})(?:\s*(утра|дня|вечера|ночи|am|pm))?\b"#)
            if let match = removeMatch(dotTime, from: &working),
                let h = match.output[1].substring.map(String.init),
                let m = match.output[2].substring.map(String.init) {
                let suffix = match.output[3].substring.map(String.init)
                if let clock = parseClock(h, minute: m, suffix: suffix) {
                    t.startHour = clock.hour; t.startMinute = clock.minute; t.foundAnything = true
                }
            } else if let pair = colonTimeMatch(colonTime, in: &working) {
                t.startHour = pair.0; t.startMinute = pair.1; t.foundAnything = true
            } else if let match = removeMatch(hourTime, from: &working),
                let h = match.output[1].substring.map(String.init) {
                let suffix = match.output[2].substring.map(String.init)
                if let clock = parseClock(h, minute: "0", suffix: suffix) {
                    t.startHour = clock.hour; t.startMinute = clock.minute; t.foundAnything = true
                }
            }
        }

        if t.endHour == nil {
            let endTimeRegex = makeRegex(#"(?i)(?:\bдо\s+|\buntil\s+)(\d{1,2})(?:[:.](\d{2}))?(?:\s*(am|pm|утра|дня|вечера))?\b"#)
            if let match = removeMatch(endTimeRegex, from: &working),
                let h = match.output[1].substring.map(String.init) {
                let m = match.output[2].substring.map(String.init) ?? "0"
                let suffix = match.output[3].substring.map(String.init)
                if let clock = parseClock(h, minute: m, suffix: suffix) {
                    t.endHour = clock.hour; t.endMinute = clock.minute
                }
            }
        }

        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
            for _ in 0..<4 {
                let range = NSRange(working.startIndex..<working.endIndex, in: working)
                let matches = detector.matches(in: working, options: [], range: range)
                guard let first = matches.first, let swiftRange = Range(first.range, in: working) else { break }
                let matchedText = String(working[swiftRange])
                if let date = first.date {
                    if t.anchorDate == nil, t.relativeDate == nil {
                        t.anchorDate = calendar.startOfDay(for: date)
                        t.hasExplicitDate = true
                        t.foundAnything = true
                    }
                    if t.startHour == nil, matchedText.range(of: #":\d{2}|\b(am|pm)\b|утра|дня|вечера"#, options: [.regularExpression, .caseInsensitive]) != nil {
                        let comps = calendar.dateComponents([.hour, .minute], from: date)
                        t.startHour = comps.hour; t.startMinute = comps.minute ?? 0
                        t.foundAnything = true
                    }
                }
                working.replaceSubrange(swiftRange, with: " ")
            }
        }

        return (t, working)
    }

    private static func colonTimeMatch(_ regex: Regex<AnyRegexOutput>, in working: inout String) -> (Int, Int)? {
        guard let match = working.firstMatch(of: regex) else { return nil }
        if let h = match.output[1].substring.map(String.init), let m = match.output[2].substring.map(String.init) {
            if let clock = parseClock(h, minute: m, suffix: match.output[3].substring.map(String.init)) {
                working.replaceSubrange(match.range, with: " ")
                return (clock.hour, clock.minute)
            }
            return nil
        }
        for pair in [(4, 5), (6, 7)] {
            if let h = match.output[pair.0].substring.map(String.init), let suffix = match.output[pair.1].substring.map(String.init),
                let clock = parseClock(h, minute: "0", suffix: suffix) {
                working.replaceSubrange(match.range, with: " ")
                return (clock.hour, clock.minute)
            }
        }
        return nil
    }

    private static func parseClock(_ raw: String) -> (hour: Int, minute: Int)? {
        var text = raw.lowercased().trimmingCharacters(in: .whitespaces)
        for word in ["утра", "дня", "вечера", "ночи", "am", "pm"] where text.hasSuffix(word) {
            text = String(text.dropLast(word.count)).trimmingCharacters(in: .whitespaces)
            return parseClock(text, minute: "0", suffix: word)
        }
        if let sep = text.firstIndex(where: { $0 == ":" || $0 == "." }) {
            let h = String(text[..<sep])
            let m = String(text[text.index(after: sep)...])
            return parseClock(h, minute: m, suffix: nil)
        }
        return parseClock(text, minute: "0", suffix: nil)
    }

    private static func parseClock(_ hourText: String, minute minuteText: String, suffix: String?) -> (hour: Int, minute: Int)? {
        guard let hourValue = Int(hourText.trimmingCharacters(in: .whitespaces)),
            let minuteValue = Int(minuteText.trimmingCharacters(in: .whitespaces)),
            (0...59).contains(minuteValue), hourValue >= 0
        else { return nil }
        var hour = hourValue
        switch suffix?.lowercased() {
        case "am", "утра":
            if hour == 12 { hour = 0 } else if hour >= 13 { return nil }
        case "pm", "вечера":
            if hour < 12 { hour += 12 } else if hour > 12 { return nil }
        case "дня":
            if hour < 12 { hour += 12 } else if hour > 12 { return nil }
        case "ночи":
            if hour == 12 { hour = 0 } else if hour > 11 { return nil }
        default:
            guard hour <= 23 else { return nil }
        }
        return (hour, minuteValue)
    }

    private static func extractExplicitDate(from working: inout String, into t: inout TimingExtraction, now: Date, calendar: Calendar) {
        struct DateSpec {
            let pattern: String
            let formats: [String]
            let locale: String
        }
        let specs = [
            DateSpec(pattern: #"\b\d{1,2}\.\d{1,2}\.\d{4}\b"#, formats: ["d.M.yyyy"], locale: "en_US_POSIX"),
            DateSpec(pattern: #"\b\d{1,2}\.\d{1,2}(?![.\d])"#, formats: ["d.M"], locale: "en_US_POSIX"),
            DateSpec(pattern: #"\b\d{4}-\d{1,2}-\d{1,2}\b"#, formats: ["yyyy-M-d"], locale: "en_US_POSIX"),
            DateSpec(pattern: #"\b\d{1,2}/\d{1,2}/\d{4}\b"#, formats: ["M/d/yyyy"], locale: "en_US_POSIX"),
            DateSpec(
                pattern: #"\b\d{1,2}\s+(?:января|февраля|марта|апреля|мая|июня|июля|августа|сентября|октября|ноября|декабря)(?:\s+\d{4}\s*г?\.?)?"#,
                formats: ["d MMMM yyyy", "d MMMM"], locale: "ru_RU"
            ),
            DateSpec(
                pattern: #"\b(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+\d{1,2}(?:,?\s+\d{4})?"#,
                formats: ["MMMM d yyyy", "MMM d yyyy", "MMMM d", "MMM d"], locale: "en_US_POSIX"
            ),
        ]
        for spec in specs {
            let regex = makeRegex(spec.pattern)
            guard let match = working.firstMatch(of: regex) else { continue }
            let matchedText = String(working[match.range]).replacingOccurrences(of: ",", with: "")
            let yearInText = matchedText.range(of: #"\d{4}"#, options: .regularExpression) != nil
            var resolved: Date?
            for format in spec.formats {
                let needsYear = format.contains("yyyy")
                if needsYear, !yearInText { continue }
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: spec.locale)
                formatter.dateFormat = format
                formatter.isLenient = false
                if needsYear {
                    guard let parsed = formatter.date(from: matchedText) else { continue }
                    resolved = parsed
                    break
                } else {
                    guard let parsed = formatter.date(from: matchedText) else { continue }
                    var comps = calendar.dateComponents([.month, .day], from: parsed)
                    comps.year = calendar.component(.year, from: now)
                    guard var candidate = calendar.date(from: comps) else { continue }
                    if calendar.startOfDay(for: candidate) < calendar.startOfDay(for: now) {
                        comps.year = (comps.year ?? 0) + 1
                        if let next = calendar.date(from: comps) { candidate = next }
                    }
                    resolved = candidate
                    break
                }
            }
            guard let resolved else { continue }
            t.anchorDate = calendar.startOfDay(for: resolved)
            t.hasExplicitDate = true
            t.foundAnything = true
            working.replaceSubrange(match.range, with: " ")
            return
        }
    }

    private static func dateAt(hour: Int, minute: Int, on day: Date, calendar: Calendar) -> Date? {
        var comps = calendar.dateComponents([.year, .month, .day], from: day)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return calendar.date(from: comps)
    }

    private static func nextHourBoundary(after now: Date, calendar: Calendar) -> Date {
        let comps = calendar.dateComponents([.year, .month, .day, .hour], from: now)
        let hourStart = calendar.date(from: comps) ?? now
        return calendar.date(byAdding: .hour, value: 1, to: hourStart) ?? now.addingTimeInterval(3600)
    }

    private static func buildEventTiming(_ t: TimingExtraction, now: Date) -> (start: Date, end: Date, isAllDay: Bool)? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let durationMinutes = (t.durationMinutes ?? 60) > 0 ? (t.durationMinutes ?? 60) : 60

        if t.isAllDay {
            let baseDay = t.anchorDate ?? (t.relativeDate.map { calendar.startOfDay(for: $0) }) ?? today
            guard baseDay >= today else { return nil }
            let days = max(1, Int((durationMinutes / 1440).rounded(.up)))
            guard let end = calendar.date(byAdding: .day, value: days, to: baseDay), end > now else { return nil }
            return (baseDay, end, true)
        }

        let start: Date?
        if let relative = t.relativeDate {
            if !t.relativeIsClockOffset, let hour = t.startHour {
                start = dateAt(hour: hour, minute: t.startMinute, on: relative, calendar: calendar)
            } else {
                start = relative
            }
        } else if t.anchorDate != nil || t.startHour != nil {
            let baseDay = t.anchorDate ?? today
            let hour = t.startHour ?? 10
            guard var candidate = dateAt(hour: hour, minute: t.startMinute, on: baseDay, calendar: calendar) else { return nil }
            if t.anchorDate == nil, candidate <= now {
                candidate = calendar.date(byAdding: .day, value: 1, to: candidate) ?? candidate
            }
            start = candidate
        } else {
            start = nextHourBoundary(after: now, calendar: calendar)
        }

        guard let resolvedStart = start, resolvedStart >= now.addingTimeInterval(-5) else { return nil }
        let end: Date?
        if let endHour = t.endHour, let onDay = dateAt(hour: endHour, minute: t.endMinute, on: resolvedStart, calendar: calendar) {
            end = onDay > resolvedStart ? onDay : calendar.date(byAdding: .day, value: 1, to: onDay)
        } else {
            end = resolvedStart.addingTimeInterval(durationMinutes * 60)
        }
        guard let resolvedEnd = end, resolvedEnd > now else { return nil }
        return (resolvedStart, resolvedEnd, false)
    }

    private static func buildReminderDue(_ t: TimingExtraction, now: Date) -> Date? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        if let relative = t.relativeDate {
            if !t.relativeIsClockOffset, let hour = t.startHour, let atTime = dateAt(hour: hour, minute: t.startMinute, on: relative, calendar: calendar) {
                return atTime > now ? atTime : nil
            }
            return relative > now ? relative : nil
        }
        guard t.anchorDate != nil || t.startHour != nil else { return nil }
        let baseDay = t.anchorDate ?? today
        if baseDay < today { return nil }
        guard let hour = t.startHour else {
            if let nine = dateAt(hour: 9, minute: 0, on: baseDay, calendar: calendar), nine > now { return nine }
            let nextHour = nextHourBoundary(after: now, calendar: calendar)
            return nextHour > now ? nextHour : nil
        }
        guard var due = dateAt(hour: hour, minute: t.startMinute, on: baseDay, calendar: calendar) else { return nil }
        if t.anchorDate == nil, due <= now {
            due = calendar.date(byAdding: .day, value: 1, to: due) ?? due
        }
        return due > now ? due : nil
    }

    private static func cleanTitle(_ input: String) -> String {
        let joined = input.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        var tokens = joined.split(separator: " ").map(String.init)
        let connectors: Set<String> = ["в", "во", "на", "со", "до", "от", "о", "об", "для", "по", "at", "on", "in", "for", "from", "to"]
        let edgeChars = CharacterSet(charactersIn: ":;—–-,").union(.whitespaces)
        while let first = tokens.first {
            let cleaned = first.trimmingCharacters(in: edgeChars).lowercased()
            if cleaned.isEmpty || connectors.contains(cleaned) { tokens.removeFirst() } else { break }
        }
        while let last = tokens.last {
            let cleaned = last.trimmingCharacters(in: edgeChars).lowercased()
            if cleaned.isEmpty || connectors.contains(cleaned) { tokens.removeLast() } else { break }
        }
        return tokens.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":;—–-")))
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'«»"))
    }
}
