/*
 * main.cpp - KiCad's formulas for transmission lines and for insulation, for the calculator of the workbench. Ours, the rest of this folder is KiCad's.
 *
 *   kicad_calc line <kind> KEY=value ... [solve=KEY | solve=BOTH]     KEY is a TRANSLINE_PARAMETERS, in m, Hz, Ohm and S/m
 *   kicad_calc insulation KEY=value ...                              in V, m, Hz; the answer is in mm
 *
 * Writes a line "KEY value" for each result, or "problem <text>".
 */
#include "iec60664.h"
#include <transline_calculations/coax.h>
#include <transline_calculations/coplanar.h>
#include <transline_calculations/coupled_microstrip.h>
#include <transline_calculations/coupled_stripline.h>
#include <transline_calculations/microstrip.h>
#include <transline_calculations/rectwaveguide.h>
#include <transline_calculations/stripline.h>
#include <transline_calculations/twistedpair.h>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <memory>
#include <stdexcept>
#include <string>

using P = TRANSLINE_PARAMETERS;

#define K( name ) { #name, P::name }
static const std::map<std::string, P> KEYS = {
    K( EPSILONR ), K( TAND ), K( H ), K( H_T ), K( T ), K( PHYS_WIDTH ), K( PHYS_DIAM_IN ), K( PHYS_S ), K( PHYS_DIAM_OUT ), K( PHYS_LEN ), K( ROUGH ), K( MUR ), K( MURC ),
    K( FREQUENCY ), K( STRIPLINE_A ), K( TWISTEDPAIR_TWIST ), K( TWISTEDPAIR_EPSILONR_ENV ), K( Z0 ), K( Z0_E ), K( Z0_O ), K( ANG_L ), K( SIGMA ), K( SKIN_DEPTH ),
    K( LOSS_DIELECTRIC ), K( LOSS_CONDUCTOR ), K( CUTOFF_FREQUENCY ), K( EPSILON_EFF ), K( EPSILON_EFF_EVEN ), K( EPSILON_EFF_ODD ), K( UNIT_PROP_DELAY ), K( UNIT_PROP_DELAY_ODD ),
    K( UNIT_PROP_DELAY_EVEN ), K( ATTEN_COND ), K( ATTEN_COND_EVEN ), K( ATTEN_COND_ODD ), K( ATTEN_DILECTRIC ), K( ATTEN_DILECTRIC_EVEN ), K( ATTEN_DILECTRIC_ODD ), K( Z_DIFF ), K( Z_COMM ),
    K( COUPLING_K ), K( CPW_BACKMETAL ), K( SOLDERMASK_PRESENT ), K( SOLDERMASK_THICKNESS ), K( SOLDERMASK_EPSILONR ), K( SOLDERMASK_TAND ), K( SOLDERMASK_FILLS_GAPS ) };

using VALUES = std::map<std::string, std::string>;

static double number( const VALUES& v, const char* key, double otherwise )
{
    auto it = v.find( key );
    return it == v.end() ? otherwise : std::atof( it->second.c_str() );
}

static int line( const std::string& kind, const VALUES& values )
{
    std::unique_ptr<TRANSLINE_CALCULATION_BASE> calc;

    if( kind == "microstrip" ) calc = std::make_unique<MICROSTRIP>();
    else if( kind == "coplanar" ) calc = std::make_unique<COPLANAR>();
    else if( kind == "coupled_microstrip" ) calc = std::make_unique<COUPLED_MICROSTRIP>();
    else if( kind == "coupled_stripline" ) calc = std::make_unique<COUPLED_STRIPLINE>();
    else if( kind == "stripline" ) calc = std::make_unique<STRIPLINE>();
    else if( kind == "coax" ) calc = std::make_unique<COAX>();
    else if( kind == "rectwaveguide" ) calc = std::make_unique<RECTWAVEGUIDE>();
    else if( kind == "twistedpair" ) calc = std::make_unique<TWISTEDPAIR>();
    else { std::printf( "problem unknown line %s\n", kind.c_str() ); return 1; }

    std::string solve;

    for( const auto& [key, value] : values )
    {
        if( key == "solve" ) { solve = value; continue; }
        auto it = KEYS.find( key );
        if( it == KEYS.end() ) { std::printf( "problem unknown value %s\n", key.c_str() ); return 1; }
        calc->SetParameter( it->second, std::atof( value.c_str() ) );
    }

    if( !solve.empty() )
    {
        SYNTHESIZE_OPTS how = SYNTHESIZE_OPTS::DEFAULT;
        const bool coupled = kind.rfind( "coupled", 0 ) == 0;

        if( coupled && solve == "PHYS_WIDTH" ) how = SYNTHESIZE_OPTS::FIX_SPACING;
        else if( coupled && solve == "PHYS_S" ) how = SYNTHESIZE_OPTS::FIX_WIDTH;
        else if( !coupled ) calc->SetSynthesizeTarget( KEYS.at( solve ) );

        if( !calc->Synthesize( how ) ) { std::printf( "problem no such line was found\n" ); return 0; }

        // The length was changed to a given electrical length. Here the length stays.
        calc->SetParameter( P::PHYS_LEN, number( values, "PHYS_LEN", 0.05 ) );
    }

    calc->Analyse();
    calc->GetAnalysisResults();

    for( const auto& [name, key] : KEYS )
    {
        double v = 0.0;
        try { v = calc->GetParameter( key ); } catch( const std::out_of_range& ) { continue; }
        std::printf( "%s %.9g\n", name.c_str(), v );
    }

    for( const auto& [key, result] : calc->GetAnalysisResults() )
        for( const auto& [name, k] : KEYS )
            if( k == key ) std::printf( "%s %.9g\n", name.c_str(), result.first );

    return 0;
}

static int insulation( const VALUES& v )
{
    IEC60664 c;
    c.SetAltitude( number( v, "altitude", 2000 ) );
    c.SetPollutionDegree( (IEC60664::POLLUTION_DEGREE) (int) number( v, "pollution", 2 ) );
    c.SetPCBMaterial( number( v, "pcb", 1 ) != 0 );
    c.SetMaterialGroup( (IEC60664::MATERIAL_GROUP) (int) number( v, "material", 3 ) );
    c.SetFrequency( number( v, "frequency", 50 ) );
    c.SetInsulationType( (IEC60664::INSULATION_TYPE) (int) number( v, "insulation", 2 ) );
    c.SetOvervoltageCategory( (IEC60664::OV_CATEGORY) (int) number( v, "category", 2 ) );
    c.SetField( (IEC60664::FIELD) (int) number( v, "field", 1 ) );
    c.SetRatedVoltage( number( v, "rated", 230 ) );
    c.SetRMSVoltage( number( v, "rms", 230 ) );
    c.SetPeakVoltage( number( v, "peak", 325 ) / 1000 );      // the tables for these two are in kV
    const double impulse = c.GetRatedImpulseWithstandVoltage();
    c.SetTransientVoltage( ( number( v, "transient", 0 ) > 0 ? number( v, "transient", 0 ) : impulse ) / 1000 );
    c.Compute();
    std::printf( "impulse %.9g\nclearance %.9g\ncreepage %.9g\ngroove %.9g\n", impulse, c.GetClearanceDistance(), c.GetCreepageDistance(), c.GetMinGrooveWidth() );
    return 0;
}

int main( int argc, char** argv )
{
    VALUES      values;
    std::string what = argc > 1 ? argv[1] : "";

    for( int i = 2; i < argc; i++ )
    {
        std::string a = argv[i];
        size_t      at = a.find( '=' );
        if( at != std::string::npos ) values[a.substr( 0, at )] = a.substr( at + 1 );
    }

    if( what == "line" && argc > 2 ) return line( argv[2], values );
    if( what == "insulation" ) return insulation( values );
    std::printf( "problem say line or insulation\n" );
    return 2;
}
