#pragma once
#include <settings/parameters.h>
#include <memory>
#include <vector>

class JSON_SETTINGS {};
class NESTED_SETTINGS
{
public:
    NESTED_SETTINGS( const std::string&, int, JSON_SETTINGS*, const std::string& ) {}
    virtual ~NESTED_SETTINGS()
    {
        for( PARAM_BASE* p : m_params ) delete p;
    }
    void LoadFromFile() {}

protected:
    std::vector<PARAM_BASE*> m_params;
};
