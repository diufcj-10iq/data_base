# Функции, процедуры, триггеры

# 1. Функция PL/pgSQL: Оценка уровня риска сектора
# Вместо "заемщика" функция оценивает риск конкретного сектора экономики в стране за указанный год. Риск рассчитывается как доля проблемных кредитов (NPL) в общих кредитах (аналог "долга к выручке" на макроуровне).

CREATE OR REPLACE FUNCTION fsi.calculate_sector_risk(
    p_country_id INT,
    p_sector_id INT,
    p_year INT
)
RETURNS VARCHAR(10)
LANGUAGE plpgsql
AS $$
DECLARE
    v_npl_value NUMERIC;
    v_total_loans NUMERIC;
    v_risk_ratio NUMERIC;
BEGIN
    -- Получаем объем проблемных кредитов (Non-performing loans)
    SELECT o.obs_value INTO v_npl_value
    FROM fsi.observation o
    JOIN fsi.series s ON o.series_id = s.series_id
    JOIN fsi.indicator i ON s.indicator_id = i.indicator_id
    WHERE s.country_id = p_country_id 
      AND s.sector_id = p_sector_id
      AND EXTRACT(YEAR FROM o.period_start) = p_year
      AND i.indicator_name ILIKE '%Non-performing loans%';

    -- Получаем объем общих кредитов (Total loans)
    SELECT o.obs_value INTO v_total_loans
    FROM fsi.observation o
    JOIN fsi.series s ON o.series_id = s.series_id
    JOIN fsi.indicator i ON s.indicator_id = i.indicator_id
    WHERE s.country_id = p_country_id 
      AND s.sector_id = p_sector_id
      AND EXTRACT(YEAR FROM o.period_start) = p_year
      AND i.indicator_name ILIKE '%Total loans%';

    -- Если данных нет, возвращаем UNKNOWN
    IF v_npl_value IS NULL OR v_total_loans IS NULL OR v_total_loans = 0 THEN
        RETURN 'UNKNOWN';
    END IF;

    -- Расчет соотношения (аналог "долг к выручке")
    v_risk_ratio := (v_npl_value / v_total_loans) * 100;

    -- Определение уровня риска
    IF v_risk_ratio > 10.0 THEN
        RETURN 'HIGH';
    ELSIF v_risk_ratio > 5.0 THEN
        RETURN 'MEDIUM';
    ELSE
        RETURN 'LOW';
    END IF;
END;
$$;

# 2. Триггер BEFORE INSERT OR UPDATE: Проверка бизнес-правил (Data Quality)
  
-- 1. Функция триггера
CREATE OR REPLACE FUNCTION fsi.check_observation_quality()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_indicator_name VARCHAR;
BEGIN
    -- Определяем имя показателя для проверяемой строки
    SELECT i.indicator_name INTO v_indicator_name
    FROM fsi.indicator i
    JOIN fsi.series s ON i.indicator_id = s.indicator_id
    WHERE s.series_id = NEW.series_id;

    -- Бизнес-правило: Если показатель измеряется в процентах и является отношением (Ratio),
    -- его значение не может быть отрицательным или превышать 100.
    -- Это отсекает аномалии типа "1.9e8", упомянутые в замечаниях к T0.
    IF v_indicator_name ILIKE '%Percent%' AND v_indicator_name ILIKE '%Ratio%' THEN
        IF NEW.obs_value < 0 OR NEW.obs_value > 100 THEN
            RAISE EXCEPTION 'Ошибка бизнес-правила (Data Quality): Значение процентного показателя (%) должно быть в диапазоне 0-100. Получено: %. Показатель: %', 
                NEW.obs_value, v_indicator_name;
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

-- 2. Привязка триггера к таблице observation
CREATE TRIGGER trg_check_observation_quality
BEFORE INSERT OR UPDATE ON fsi.observation
FOR EACH ROW
EXECUTE FUNCTION fsi.check_observation_quality();

-- Обоснование: Гарантирует целостность данных на уровне БД. Согласно матрице доступа, fsi_loader может делать INSERT в observation, но не должен иметь возможности загрузить экономически невозможные значения, которые пройдут синтаксическую проверку типа NUMERIC(26,10), но нарушат логику.

# 3. Триггер аудита для таблиц коммерческой тайны





